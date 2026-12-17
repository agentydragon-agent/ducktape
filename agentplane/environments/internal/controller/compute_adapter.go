package sandboxcontroller

import (
	"context"
	"errors"
	"time"

	"github.com/agentydragon/ducktape/agentplane/environments/internal/compute"
	"github.com/agentydragon/ducktape/agentplane/environments/internal/kubeobserve"
	"github.com/agentydragon/ducktape/agentplane/environments/internal/lifecycle"
	sandboxapi "github.com/agentydragon/ducktape/agentplane/sandboxes/api"
)

// controllerCompute adapts the Sandbox controller's scoped request to the generic lifecycle
// contract. Kubernetes observations and every workload transition pass through KubernetesBackend.
type controllerCompute struct {
	reconciler     *Reconciler
	sandbox        *sandboxapi.Sandbox
	workload       workload
	running        bool
	gate           *unready
	step           computeStep
	needsRuntime   bool
	blocked        *unready
	credentialGate *unready
	err            error
}

type computeStep uint8

const (
	computeStepCredentials computeStep = iota
	computeStepWorkload
)

func (c *controllerCompute) Capabilities(context.Context, compute.ProfileRevision) (compute.Capabilities, error) {
	return compute.Capabilities{
		Managed:      true,
		Continuities: []compute.Continuity{compute.ContinuityNone, compute.ContinuityDurableFiles, compute.ContinuityProcesses},
		StorageLayouts: []string{
			"DirectoryTree", "RawDiskImage", "BlockFilesystem",
		},
	}, nil
}

func (c *controllerCompute) Observe(ctx context.Context, assignment compute.Assignment) (compute.ComputeState, error) {
	observed, err := kubeobserve.Read(ctx, c.reconciler.Kube.uncached, c.sandbox, c.reconciler.Kube.kubeVirt)
	if err != nil {
		return compute.ComputeState{}, err
	}
	state := observed.State(assignment)
	if state.Phase == compute.Unknown && observed.Pod == nil && observed.VM == nil && observed.VMI == nil && observed.Launcher == nil {
		// Only the uncached API reader's complete successful read proves absence.
		state.Phase = compute.Absent
	}
	return state, nil
}

func (c *controllerCompute) Reconcile(ctx context.Context, intent compute.Intent) (compute.Progress, error) {
	assignment := compute.Assignment{EnvironmentUID: string(c.sandbox.UID), Installation: c.sandbox.Namespace, Epoch: string(c.sandbox.UID)}
	if intent.Assignment != assignment {
		return compute.Progress{}, lifecycle.ErrIncompleteObservation
	}
	if intent.Goal == compute.GoalRemoved {
		if c.step != computeStepWorkload {
			return compute.Progress{}, errors.New("compute removal is not valid during credential reconciliation")
		}
		c.blocked, c.err = c.reconciler.Kube.teardown(ctx, c.sandbox, c.workload)
		return compute.Progress{Kind: compute.ProgressSubmitted}, nil
	}
	if (intent.Goal == compute.GoalRunning) != c.running {
		return compute.Progress{}, errors.New("compute intent does not match the active Sandbox reconciliation")
	}
	switch c.step {
	case computeStepCredentials:
		c.workload, c.credentialGate, c.err = c.reconciler.ensureRuntimeCredential(ctx, c.sandbox, c.workload, c.needsRuntime)
	case computeStepWorkload:
		c.workload, c.blocked, c.err = c.reconciler.Kube.reconcileWorkload(ctx, c.reconciler, c.sandbox, c.workload, c.running, c.gate)
	default:
		return compute.Progress{}, errors.New("unknown Kubernetes compute step")
	}
	return compute.Progress{Kind: compute.ProgressSubmitted}, nil
}

func (r *Reconciler) reconcileComputeCredentials(ctx context.Context, sandbox *sandboxapi.Sandbox, w workload, needsRuntime bool) (workload, *unready, error) {
	if sandbox.Spec.TemplateUID == "" {
		return w, &unready{reason: "TemplateNotFound", message: "Sandbox has no recorded UID for template " + sandbox.Spec.Template}, nil
	}
	assignment := compute.Assignment{EnvironmentUID: string(sandbox.UID), Installation: sandbox.Namespace, Epoch: string(sandbox.UID)}
	requirements := computeRequirements(sandbox, w)
	goal := compute.GoalSuspended
	if sandboxRunning(sandbox) {
		goal = compute.GoalRunning
	}
	intent := compute.Intent{Assignment: assignment, Generation: uint64(max(sandbox.Generation, 0)), Goal: goal, Preserve: requirements.Continuity}
	backend := &controllerCompute{
		reconciler: r, sandbox: sandbox, workload: w, running: goal == compute.GoalRunning,
		step: computeStepCredentials, needsRuntime: needsRuntime,
	}
	_, err := (lifecycle.Engine{Compute: backend}).Reconcile(ctx,
		compute.ProfileRevision{UID: sandbox.Spec.TemplateUID, Revision: sandbox.Spec.TemplateUID}, requirements, intent)
	if err != nil {
		if errors.Is(err, lifecycle.ErrIncompleteObservation) {
			return w, &unready{reason: "ComputeObservationIncomplete", message: err.Error(), retryAfter: 2 * time.Second}, nil
		}
		return w, nil, err
	}
	if backend.err != nil {
		return backend.workload, nil, backend.err
	}
	return backend.workload, backend.credentialGate, nil
}

func (r *Reconciler) reconcileCompute(ctx context.Context, sandbox *sandboxapi.Sandbox, w workload, running bool, gate *unready) (workload, *unready, error) {
	assignment := compute.Assignment{EnvironmentUID: string(sandbox.UID), Installation: sandbox.Namespace, Epoch: string(sandbox.UID)}
	profile := compute.ProfileRevision{UID: sandbox.Spec.TemplateUID, Revision: sandbox.Spec.TemplateUID}
	requirements := computeRequirements(sandbox, w)
	goal := compute.GoalSuspended
	if running {
		goal = compute.GoalRunning
	}
	intent := compute.Intent{Assignment: assignment, Generation: uint64(max(sandbox.Generation, 0)), Goal: goal, Preserve: requirements.Continuity}
	backend := &controllerCompute{reconciler: r, sandbox: sandbox, workload: w, running: running, gate: gate, step: computeStepWorkload}
	progress, err := (lifecycle.Engine{Compute: backend}).Reconcile(ctx, profile, requirements, intent)
	if err != nil {
		if !errors.Is(err, lifecycle.ErrIncompleteObservation) {
			return w, nil, err
		}
		return w, &unready{reason: "ComputeObservationIncomplete", message: err.Error(), retryAfter: 2 * time.Second}, nil
	}
	if backend.err != nil {
		return backend.workload, nil, backend.err
	}
	if backend.blocked != nil {
		return backend.workload, backend.blocked, nil
	}
	if progress.Kind == compute.ProgressBlocked || progress.Kind == compute.ProgressWaiting {
		return backend.workload, &unready{reason: progress.Reason, message: progress.Message, retryAfter: progress.RetryAfter}, nil
	}
	return backend.workload, nil, nil
}

func (r *Reconciler) validateCompute(ctx context.Context, sandbox *sandboxapi.Sandbox, w workload) (*unready, error) {
	backend := &controllerCompute{reconciler: r, sandbox: sandbox, workload: w}
	err := (lifecycle.Engine{Compute: backend}).Validate(ctx,
		compute.ProfileRevision{UID: sandbox.Spec.TemplateUID, Revision: sandbox.Spec.TemplateUID}, computeRequirements(sandbox, w))
	if errors.Is(err, compute.ErrUnsupportedLifecycle) {
		return &unready{reason: "UnsupportedLifecycle", message: err.Error()}, nil
	}
	return nil, err
}

func (r *Reconciler) reconcileComputeRemoval(ctx context.Context, sandbox *sandboxapi.Sandbox, w workload) (*unready, error) {
	if sandbox.Spec.TemplateUID == "" {
		return &unready{reason: "TemplateNotFound", message: "Sandbox has no recorded UID for template " + sandbox.Spec.Template}, nil
	}
	backend := &controllerCompute{reconciler: r, sandbox: sandbox, workload: w, step: computeStepWorkload}
	profile := compute.ProfileRevision{UID: sandbox.Spec.TemplateUID, Revision: sandbox.Spec.TemplateUID}
	requirements := computeRequirements(sandbox, w)
	intent := compute.Intent{
		Assignment: compute.Assignment{EnvironmentUID: string(sandbox.UID), Installation: sandbox.Namespace, Epoch: string(sandbox.UID)},
		Generation: uint64(max(sandbox.Generation, 0)), Goal: compute.GoalRemoved, Preserve: requirements.Continuity,
	}
	_, err := (lifecycle.Engine{Compute: backend}).Reconcile(ctx, profile, requirements, intent)
	if err != nil {
		if errors.Is(err, lifecycle.ErrIncompleteObservation) {
			return &unready{reason: "ComputeObservationIncomplete", message: err.Error(), retryAfter: 2 * time.Second}, nil
		}
		return nil, err
	}
	return backend.blocked, backend.err
}

func computeRequirements(sandbox *sandboxapi.Sandbox, w workload) compute.Requirements {
	continuity := compute.ContinuityDurableFiles
	if (sandbox.Status.Volumes != nil && sandbox.Status.Volumes.State != nil && sandbox.Status.Volumes.State.Layout.Type == "RawDiskImage") || isFirecrackerPod(w.pod) {
		continuity = compute.ContinuityProcesses
	}
	requirements := compute.Requirements{Control: compute.ControlManaged, Continuity: continuity}
	if volumes := sandbox.Status.Volumes; volumes != nil && volumes.State != nil {
		requirements.NeedsStorage = true
		requirements.StorageLayout = string(volumes.State.Layout.Type)
	}
	return requirements
}

func (k *KubernetesBackend) reconcileWorkload(ctx context.Context, r *Reconciler, sandbox *sandboxapi.Sandbox, w workload, running bool, gate *unready) (workload, *unready, error) {
	if isFirecrackerPod(w.pod) {
		blocked, err := r.convergeFirecracker(ctx, sandbox, w.pod, running)
		return w, blocked, err
	}
	return r.converge(ctx, sandbox, w, running, gate)
}

var _ compute.Compute = (*controllerCompute)(nil)

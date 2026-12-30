package templatespec

import (
	"slices"

	corev1 "k8s.io/api/core/v1"
	kubevirtv1 "kubevirt.io/api/core/v1"
)

// TemplateInvalidError is why a template cannot start a Sandbox of any kind.
type TemplateInvalidError struct{ Message string }

func (e *TemplateInvalidError) Error() string { return e.Message }

// VolumeLayoutError is why a template's state, Runtime or workspace volume cannot hold its declared layout.
type VolumeLayoutError struct{ Message string }

func (e *VolumeLayoutError) Error() string { return e.Message }

func layoutMismatch(message string) error { return &VolumeLayoutError{Message: message} }

// ClaimMode is the claim's volume mode, Filesystem when unset.
func ClaimMode(spec corev1.PersistentVolumeClaimSpec) corev1.PersistentVolumeMode {
	if spec.VolumeMode == nil {
		return corev1.PersistentVolumeFilesystem
	}
	return *spec.VolumeMode
}

// ValidateTemplateSpec checks what a template must hold to start an Environment: exactly one of Pod or VM,
// and state and workspace volumes whose layouts that kind can attach. It returns a TemplateInvalidError or a
// VolumeLayoutError.
func ValidateTemplateSpec(spec *EnvironmentTemplateSpec) error {
	if (spec.Pod == nil) == (spec.VM == nil) {
		return &TemplateInvalidError{Message: "must set exactly one of pod or vm"}
	}
	if err := validateStateVolume(spec.StateVolume); err != nil {
		return err
	}
	return validateWorkspace(spec)
}

func validateStateVolume(volume StateVolume) error {
	if volume.Name == "" {
		return layoutMismatch("state volume name is empty")
	}
	layout := volume.Layout
	if ClaimMode(volume.Claim) != corev1.PersistentVolumeFilesystem {
		return layoutMismatch("state volume requires a Filesystem claim")
	}
	if layout.Type != DirectoryTree || layout.Filesystem != "" {
		return layoutMismatch("Pod and VM state volumes require DirectoryTree")
	}
	return nil
}

func validateWorkspace(spec *EnvironmentTemplateSpec) error {
	w := spec.WorkspaceVolume
	if spec.WorkspaceScratch != nil {
		if w != nil {
			return &TemplateInvalidError{Message: "workspace PVC and scratch workspace are mutually exclusive"}
		}
		return validateScratchWorkspace(spec, spec.WorkspaceScratch)
	}
	if w == nil {
		return nil
	}
	if w.Name == "" || w.Name == spec.StateVolume.Name {
		return layoutMismatch("workspace volume name is empty or conflicts with the state volume")
	}
	switch w.Layout.Type {
	case DirectoryTree:
		if w.Layout.Filesystem != "" || ClaimMode(w.Claim) != corev1.PersistentVolumeFilesystem {
			return layoutMismatch("DirectoryTree requires a Filesystem claim and no filesystem field")
		}
	case RawDiskImage, BlockFilesystem:
		mode := corev1.PersistentVolumeFilesystem
		if w.Layout.Type == BlockFilesystem {
			mode = corev1.PersistentVolumeBlock
		}
		if w.Layout.Filesystem != "ext4" || ClaimMode(w.Claim) != mode {
			return layoutMismatch("disk layouts require explicit ext4 and a matching claim volumeMode")
		}
		if spec.Pod != nil {
			return layoutMismatch("disk workspaces cannot attach to a Pod")
		}
	default:
		return layoutMismatch("workspace layout type is not supported")
	}
	if spec.Pod != nil {
		if slices.ContainsFunc(spec.Pod.Spec.Volumes, func(v corev1.Volume) bool { return v.Name == w.Name }) {
			return layoutMismatch("template defines the managed workspace volume itself")
		}
		mounted := false
		for _, container := range append(slices.Clone(spec.Pod.Spec.Containers), spec.Pod.Spec.InitContainers...) {
			if slices.ContainsFunc(container.VolumeDevices, func(v corev1.VolumeDevice) bool { return v.Name == w.Name }) {
				return layoutMismatch("DirectoryTree requires a regular Pod volume mount")
			}
			mounted = mounted || slices.ContainsFunc(container.VolumeMounts, func(v corev1.VolumeMount) bool { return v.Name == w.Name && v.MountPath != "" })
		}
		if !mounted {
			return layoutMismatch("Pod workspace has no volume mount of its declared name")
		}
		return nil
	}
	if spec.VM.Template == nil {
		return layoutMismatch("VM template is missing its instance template")
	}
	instance := &spec.VM.Template.Spec
	if slices.ContainsFunc(instance.Volumes, func(v kubevirtv1.Volume) bool { return v.Name == w.Name }) ||
		slices.ContainsFunc(spec.VM.DataVolumeTemplates, func(v kubevirtv1.DataVolumeTemplateSpec) bool { return v.Name == w.Name }) ||
		slices.ContainsFunc(instance.Domain.Devices.Filesystems, func(v kubevirtv1.Filesystem) bool { return v.Name == w.Name }) {
		return layoutMismatch("template defines the managed workspace attachment itself")
	}
	disk := slices.ContainsFunc(instance.Domain.Devices.Disks, func(d kubevirtv1.Disk) bool { return d.Name == w.Name && d.Disk != nil })
	if w.Layout.Type == DirectoryTree {
		if slices.ContainsFunc(instance.Domain.Devices.Disks, func(d kubevirtv1.Disk) bool { return d.Name == w.Name }) {
			return layoutMismatch("DirectoryTree attaches to a VM through virtiofs, not a disk")
		}
	} else if !disk {
		return layoutMismatch("disk workspace needs a disk device of its declared name")
	}
	return nil
}

func validateScratchWorkspace(spec *EnvironmentTemplateSpec, scratch *corev1.Volume) error {
	if spec.Pod == nil {
		return &TemplateInvalidError{Message: "scratch workspace requires a Pod template"}
	}
	if scratch.Name == "" || scratch.Name == spec.StateVolume.Name || scratch.EmptyDir == nil ||
		scratch.VolumeSource != (corev1.VolumeSource{EmptyDir: scratch.EmptyDir}) {
		return &TemplateInvalidError{Message: "scratch workspace must be a named emptyDir volume"}
	}
	if scratch.EmptyDir.Medium != corev1.StorageMediumDefault {
		return &TemplateInvalidError{Message: "scratch workspace must use disk-backed emptyDir storage"}
	}
	if scratch.EmptyDir.SizeLimit == nil || scratch.EmptyDir.SizeLimit.Sign() <= 0 {
		return &TemplateInvalidError{Message: "scratch workspace disk emptyDir needs a positive sizeLimit"}
	}
	if slices.ContainsFunc(spec.Pod.Spec.Volumes, func(v corev1.Volume) bool { return v.Name == scratch.Name }) {
		return &TemplateInvalidError{Message: "template defines the scratch workspace volume itself"}
	}
	mounted := false
	containers := append(slices.Clone(spec.Pod.Spec.Containers), spec.Pod.Spec.InitContainers...)
	for _, container := range containers {
		mounted = mounted || slices.ContainsFunc(container.VolumeMounts, func(mount corev1.VolumeMount) bool {
			return mount.Name == scratch.Name && mount.MountPath != ""
		})
		request, requestSet := container.Resources.Requests[corev1.ResourceEphemeralStorage]
		limit, limitSet := container.Resources.Limits[corev1.ResourceEphemeralStorage]
		if !requestSet || request.Sign() <= 0 || !limitSet || limit.Sign() <= 0 {
			return &TemplateInvalidError{Message: "scratch workspace requires positive ephemeral-storage requests and limits on every container"}
		}
	}
	if !mounted {
		return &TemplateInvalidError{Message: "Pod scratch workspace has no volume mount of its declared name"}
	}
	return nil
}

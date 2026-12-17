package volumebacking

import (
	"context"
	"fmt"
	"time"

	"github.com/agentydragon/ducktape/agentplane/environments/internal/recordstore"
	pb "github.com/agentydragon/ducktape/agentplane/environments/provisioning/v1"
	"github.com/google/uuid"
	corev1 "k8s.io/api/core/v1"
	apierrors "k8s.io/apimachinery/pkg/api/errors"
	"k8s.io/apimachinery/pkg/api/resource"
	metav1 "k8s.io/apimachinery/pkg/apis/meta/v1"
	"k8s.io/apimachinery/pkg/util/validation"
	"sigs.k8s.io/controller-runtime/pkg/client"
)

// Reconcile provisions or deletes the PVC named by a desired-volume snapshot, then
// reports a point-in-time observation. reader must bypass informer caches; writes
// use writer. A report never pins a claim or authorizes deleting a replacement.
func Reconcile(ctx context.Context, reader client.Reader, writer client.Writer, desired *pb.DesiredVolume) (*pb.ReportPVCRequest, error) {
	if reader == nil || writer == nil {
		return nil, fmt.Errorf("PVC reader and writer are required")
	}
	if err := validateDesired(desired); err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()

	report := &pb.ReportPVCRequest{
		VolumeUid: desired.GetVolumeUid(), Revision: desired.GetRevision(),
		ClaimNamespace: desired.GetClaimNamespace(), ClaimName: desired.GetClaimName(),
	}
	key := client.ObjectKey{Namespace: desired.GetClaimNamespace(), Name: desired.GetClaimName()}

	if desired.GetPinnedClaimUid() == "" {
		if desired.GetDeleting() {
			return missingReport(report), nil
		}
		expected, err := desiredPVC(desired)
		if err != nil {
			return nil, err
		}
		pvc, err := createOrRecover(ctx, reader, writer, expected)
		if err != nil {
			return nil, err
		}
		return presentReport(report, pvc)
	}

	pvc := new(corev1.PersistentVolumeClaim)
	if err := reader.Get(ctx, key, pvc); err != nil {
		if apierrors.IsNotFound(err) {
			return missingReport(report), nil
		}
		return nil, fmt.Errorf("read PVC %s: %w", key, err)
	}
	if pvc.UID == "" {
		return nil, fmt.Errorf("PVC %s has no UID", key)
	}
	if desired.GetDeleting() && string(pvc.UID) == desired.GetPinnedClaimUid() {
		uid := pvc.UID
		if err := writer.Delete(ctx, pvc, client.Preconditions{UID: &uid}); err != nil && !apierrors.IsNotFound(err) {
			return nil, fmt.Errorf("delete pinned PVC %s: %w", key, err)
		}
		pvc = new(corev1.PersistentVolumeClaim)
		if err := reader.Get(ctx, key, pvc); err != nil {
			if apierrors.IsNotFound(err) {
				return missingReport(report), nil
			}
			return nil, fmt.Errorf("observe deleted PVC %s: %w", key, err)
		}
		if pvc.UID == "" {
			return nil, fmt.Errorf("PVC %s has no UID", key)
		}
	}
	return presentReport(report, pvc)
}

func validateDesired(v *pb.DesiredVolume) error {
	if v == nil {
		return fmt.Errorf("desired volume is required")
	}
	id, err := uuid.Parse(v.GetVolumeUid())
	if err != nil || id == uuid.Nil || id.String() != v.GetVolumeUid() {
		return fmt.Errorf("expected canonical volume UID")
	}
	if v.GetRevision() == "" {
		return fmt.Errorf("desired volume revision is required")
	}
	if len(validation.IsDNS1123Label(v.GetClaimNamespace())) != 0 || len(validation.IsDNS1123Subdomain(v.GetClaimName())) != 0 {
		return fmt.Errorf("invalid PVC namespace or name")
	}
	if v.GetPurpose() != "Workspace" && v.GetPurpose() != "HarnessStore" {
		return fmt.Errorf("unsupported volume purpose %q", v.GetPurpose())
	}
	if len(validation.IsDNS1123Subdomain(v.GetStorageClass())) != 0 || v.GetCapacityBytes() <= 0 {
		return fmt.Errorf("storage class and positive capacity are required")
	}
	if v.GetLayout() != "DirectoryTree" && v.GetLayout() != "RawDiskImage" && v.GetLayout() != "BlockFilesystem" {
		return fmt.Errorf("unsupported volume layout %q", v.GetLayout())
	}
	if v.GetPinnedClaimUid() == "" && !v.GetDeleting() {
		provisionID, err := uuid.Parse(v.GetProvisionId())
		if err != nil || provisionID == uuid.Nil || provisionID.String() != v.GetProvisionId() {
			return fmt.Errorf("expected canonical PVC provision ID")
		}
	}
	return nil
}

func desiredPVC(v *pb.DesiredVolume) (*corev1.PersistentVolumeClaim, error) {
	provisionID, err := uuid.Parse(v.GetProvisionId())
	if err != nil || provisionID == uuid.Nil || provisionID.String() != v.GetProvisionId() {
		return nil, fmt.Errorf("expected canonical PVC provision ID")
	}
	mode := corev1.PersistentVolumeFilesystem
	if v.GetLayout() == "BlockFilesystem" {
		mode = corev1.PersistentVolumeBlock
	}
	return provisionedPVC(v.GetClaimNamespace(), v.GetClaimName(), provisionID.String(), v.GetStorageClass(), v.GetCapacityBytes(), mode), nil
}

func provisionedPVC(namespace, name, provisionID, storageClass string, capacity int64, mode corev1.PersistentVolumeMode) *corev1.PersistentVolumeClaim {
	return &corev1.PersistentVolumeClaim{
		ObjectMeta: metav1.ObjectMeta{
			Name: name, Namespace: namespace,
			Annotations: map[string]string{provisionAnnotation: provisionID},
		},
		Spec: corev1.PersistentVolumeClaimSpec{
			StorageClassName: &storageClass, VolumeMode: &mode,
			AccessModes: []corev1.PersistentVolumeAccessMode{corev1.ReadWriteOnce},
			Resources: corev1.VolumeResourceRequirements{Requests: corev1.ResourceList{
				corev1.ResourceStorage: *resource.NewQuantity(capacity, resource.BinarySI),
			}},
		},
	}
}

func createOrRecover(ctx context.Context, reader client.Reader, writer client.Writer, expected *corev1.PersistentVolumeClaim) (*corev1.PersistentVolumeClaim, error) {
	key := client.ObjectKeyFromObject(expected)
	want := expected.DeepCopy()
	if err := writer.Create(ctx, expected); err != nil {
		if !apierrors.IsAlreadyExists(err) {
			return nil, fmt.Errorf("create PVC %s: %w", key, err)
		}
		found := new(corev1.PersistentVolumeClaim)
		if err := reader.Get(ctx, key, found); err != nil {
			return nil, fmt.Errorf("recover PVC create %s: %w", key, err)
		}
		if !matchesProvision(found, want) {
			return nil, recordstore.ErrVolumeConflict
		}
		return found, nil
	}
	if !matchesProvision(expected, want) {
		return nil, recordstore.ErrVolumeConflict
	}
	return expected, nil
}

func matchesProvision(pvc, expected *corev1.PersistentVolumeClaim) bool {
	spec, want := pvc.Spec, expected.Spec
	if pvc.UID == "" || client.ObjectKeyFromObject(pvc) != client.ObjectKeyFromObject(expected) || !pvc.DeletionTimestamp.IsZero() || len(pvc.OwnerReferences) != 0 ||
		pvc.Annotations[provisionAnnotation] == "" || pvc.Annotations[provisionAnnotation] != expected.Annotations[provisionAnnotation] ||
		spec.StorageClassName == nil || want.StorageClassName == nil || *spec.StorageClassName != *want.StorageClassName ||
		spec.VolumeMode == nil || want.VolumeMode == nil || *spec.VolumeMode != *want.VolumeMode ||
		spec.Resources.Requests.Storage() == nil || want.Resources.Requests.Storage() == nil || !spec.Resources.Requests.Storage().Equal(*want.Resources.Requests.Storage()) ||
		len(spec.AccessModes) != 1 || len(want.AccessModes) != 1 || spec.AccessModes[0] != want.AccessModes[0] ||
		spec.Selector != nil || spec.VolumeName != "" || spec.DataSource != nil || spec.DataSourceRef != nil || spec.VolumeAttributesClassName != nil ||
		len(spec.Resources.Requests) != 1 || len(spec.Resources.Limits) != 0 ||
		len(want.Resources.Requests) != 1 || len(want.Resources.Limits) != 0 {
		return false
	}
	return true
}

func missingReport(report *pb.ReportPVCRequest) *pb.ReportPVCRequest {
	report.Observation = &pb.ReportPVCRequest_Missing{Missing: &pb.PVCNotFound{}}
	return report
}

func presentReport(report *pb.ReportPVCRequest, pvc *corev1.PersistentVolumeClaim) (*pb.ReportPVCRequest, error) {
	if pvc.UID == "" {
		return nil, fmt.Errorf("PVC %s/%s has no UID", pvc.Namespace, pvc.Name)
	}
	var phase pb.ObservedPVC_Phase
	switch pvc.Status.Phase {
	case "", corev1.ClaimPending:
		phase = pb.ObservedPVC_PHASE_PENDING
	case corev1.ClaimBound:
		phase = pb.ObservedPVC_PHASE_BOUND
	case corev1.ClaimLost:
		phase = pb.ObservedPVC_PHASE_LOST
	default:
		return nil, fmt.Errorf("PVC %s/%s has unrecognized phase %q", pvc.Namespace, pvc.Name, pvc.Status.Phase)
	}
	var capacity int64
	if quantity, ok := pvc.Status.Capacity[corev1.ResourceStorage]; ok {
		capacity = quantity.Value()
	}
	var created int64
	if !pvc.CreationTimestamp.IsZero() {
		created = pvc.CreationTimestamp.Time.UnixNano()
	}
	report.Observation = &pb.ReportPVCRequest_Present{Present: &pb.ObservedPVC{
		Uid: string(pvc.UID), Phase: phase, Terminating: !pvc.DeletionTimestamp.IsZero(),
		CreatedUnixNano: created, CapacityBytes: capacity,
	}}
	return report, nil
}

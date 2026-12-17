package compute

import (
	"errors"
	"testing"
)

func TestRequirementsValidateContinuityAndStorageBeforeEffects(t *testing.T) {
	caps := Capabilities{
		Managed: true, Continuities: []Continuity{ContinuityDurableFiles},
		StorageLayouts: []string{"DirectoryTree"},
	}
	for name, requirement := range map[string]Requirements{
		"cold retained files": {Control: ControlManaged, Continuity: ContinuityDurableFiles, NeedsStorage: true, StorageLayout: "DirectoryTree"},
		"no continuity":       {Control: ControlManaged, Continuity: ContinuityNone},
	} {
		t.Run(name, func(t *testing.T) {
			if err := requirement.Validate(&caps); err != nil {
				t.Fatal(err)
			}
		})
	}
	for name, requirement := range map[string]Requirements{
		"checkpoint":     {Control: ControlManaged, Continuity: ContinuityProcesses},
		"unknown layout": {Control: ControlManaged, NeedsStorage: true, StorageLayout: "BlockDevice"},
		"missing layout": {Control: ControlManaged, NeedsStorage: true},
	} {
		t.Run(name, func(t *testing.T) {
			if err := requirement.Validate(&caps); !errors.Is(err, ErrUnsupportedLifecycle) && !errors.Is(err, ErrComputeUnavailable) {
				t.Fatalf("Validate() = %v, want capability rejection", err)
			}
		})
	}
	if err := (Requirements{Control: ControlManaged}).Validate(nil); !errors.Is(err, ErrComputeUnavailable) {
		t.Fatalf("missing backend = %v, want unavailable", err)
	}
}

func TestEnrolledOnlyRequiresNoComputeOrStorage(t *testing.T) {
	requirements := Requirements{Control: ControlEnrolledOnly, Continuity: ContinuityNone}
	if err := requirements.Validate(nil); err != nil {
		t.Fatalf("enrolled-only without a provider = %v", err)
	}
	for _, incompatible := range []Requirements{
		{Control: ControlEnrolledOnly, Continuity: ContinuityDurableFiles},
		{Control: ControlEnrolledOnly, NeedsStorage: true, StorageLayout: "DirectoryTree"},
	} {
		if err := incompatible.Validate(nil); !errors.Is(err, ErrUnsupportedLifecycle) {
			t.Fatalf("incompatible enrolled-only requirements = %v", err)
		}
	}
}

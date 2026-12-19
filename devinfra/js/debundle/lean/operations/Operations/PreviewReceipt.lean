module

public import Operations.GraphTrace
public import Operations.StartupTransfer
public import EsmSplit.CoreJS.SuspendingEquivalence

@[expose] public section

namespace EsmSplit.Approaches.Operations
open CoreJS CoreJS.LinkedBehavior

/-- Keep the selected strength even if a stronger family was saved. Absence
of machine evidence does not change the accepted placement or its report. -/
def CheckedSchedule.preview? {ps p q} (layout : CheckedSchedule ps p q) :
    Option (PLift (Machine.Suspending.Equivalent layout.proof.strength (HostPromise.Worlds ps) p q)) := do
  let ⟨family⟩ ← layout.checkedFor?
  return ⟨Machine.Suspending.Equivalent.of_runs layout.proof.strength fun w hw d n =>
    MachineCheckpoint.transfer (family.before w hw d n)⟩

/-- Preview supplies no startup witness. Its proof concerns the program
reinstalled from the very files whose decode was checked. -/
structure GraphState.PublishedPreview (state : GraphState) (actual : Except String Program) : Prop
    extends state.Readback true actual where
  guarantee : ∀ output, reinstall actual state.templates = .ok output →
    Machine.Suspending.Equivalent state.layout.strength (HostPromise.Worlds state.promises)
      state.installed output

theorem GraphState.Readback.publishPreview {state : GraphState} {actual}
    (files : state.Readback true actual)
    (machine : Machine.Suspending.Equivalent state.layout.strength (HostPromise.Worlds state.promises)
      state.installed state.layout.installed) : state.PublishedPreview actual := by
  refine ⟨files, fun output installed => ?_⟩
  rwa [← Except.ok.inj (files.installed.symm.trans installed)]

end EsmSplit.Approaches.Operations
end

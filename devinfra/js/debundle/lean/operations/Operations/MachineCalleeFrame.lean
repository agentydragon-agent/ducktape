module

import EsmSplit.CoreJS.MachineAllFrames
public import EsmSplit.CoreJS.MachineResetRoots
public import Operations.MachineResetFrame

public section

namespace EsmSplit.Approaches.Operations.MachineCalleeFrame

open CoreJS CoreJS.Machine

/-- A later [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) can
reuse both the resolved binding and the object inspected at link time.
The prefix may suspend an activation or queue jobs. Its successful run
must protect the object's region and the binding used to call it. -/
theorem retain {w : World} {G : Nat → Prop} {R : Addr → Prop} {A : HeapNode → Prop}
    {src fn : Addr} {units : List LinkedUnit} {s t : State w} {n : Nat}
    (frames : ∀ m, RunFrame w G fn.region R A m)
    (scope : units.all fun u => MachineScope.supported u.stmt)
    (roots : ∀ u ∈ units, Runs G fn.region (u.id + 1) ∧ Env.Safe A (u.env.capture u.stmt.free))
    (access : Access [] A s) (root : s.region = 0) (protect : src.region = fn.region ∨ R src)
    (normal : Machine.runUnits n units s = .ok () t) :
    t.cellAt src = s.cellAt src ∧ t.objAt fn = s.objAt fn := by
  obtain ⟨_, _, heap, cells⟩ := MachineResetFrame.runUnits_ok (frames n) scope roots access root normal
  exact ⟨cells src protect, by simp only [State.objAt, heap]⟩

open CoreJS.LinkedBehavior

/-- Check a projected prefix once. The caller supplies the addresses
resolved from the original binding and heap. Any successful run from a
linked state retains both observations, including the closure code. -/
def check? (ready : State World.probe) (pre : List LinkedUnit) (src fn : Addr) :
    Option (PLift (∀ (w : World) (d : Display) (n : Nat) (t : State w),
      Machine.runUnits n pre (linkState w d ready) = .ok () t →
      t.cellAt src = ready.cellAt src ∧ t.objAt fn = ready.objAt fn)) := do
  let .isTrue same := (inferInstance : Decidable (src.region = fn.region)) | none
  let .isTrue root := (inferInstance : Decidable (ready.region = 0)) | none
  let .isTrue scope := (inferInstance : Decidable (pre.all fun u => MachineScope.supported u.stmt)) | none
  let ⟨isolated⟩ ← checkResetRoots? ready fn pre
  return ⟨by
    intro w d n t ran
    have roots := isolated.forWorld w d
    have frames := fun m => (allFrames (W := w) roots.away roots.objects roots.cells roots.intrinsic m).2
    exact retain frames scope (fun u hu => ⟨roots.runs u hu, roots.safe u hu⟩)
      roots.access root (.inl same) ran⟩

end EsmSplit.Approaches.Operations.MachineCalleeFrame

end

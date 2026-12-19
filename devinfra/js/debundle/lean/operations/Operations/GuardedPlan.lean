module

public import Operations.ArithmeticCuts

@[expose] public section

namespace EsmSplit.Approaches.Operations.GuardedPlan

open CoreJS CoreJS.LinkedBehavior AlignedScalarRows ScalarSchedule ScheduleFrontier

variable {p q : Program} {pair : CheckedProbePair p q} {f : Nat → Effect}

/-- Order evidence alone. The caller still owes the two semantic cuts on these slots. -/
structure Witness (pair : CheckedProbePair p q) (f : Nat → Effect) : Prop where
  aligned : Alignment pair
  ok : (slots pair).validate f = true

def check (pair : CheckedProbePair p q) (f : Nat → Effect) : Except String (PLift (Witness pair f)) := do
  let x := slots pair
  let ⟨⟨a, keys⟩⟩ ← checkWith pair (C := x.check = true) fun _ => do
    let ⟨ok⟩ ← x.checkKeys
    have cov := ScheduleIndex.coverage ok
    return ⟨⟨ok, by simpa [x, slots, ScheduleIndex.ofKeys] using cov.distinct,
      by simpa [x, slots, ScheduleIndex.ofKeys] using cov.keyPerm⟩⟩
  if ok : ScheduleFrontier.scan f x.rank {} x.source then
    return ⟨⟨a, ScheduleIndex.validated keys ok⟩⟩
  else throw "conflicting schedule"

def Witness.plan (h : Witness pair f) : ProjectedSchedule.Plan := ArithmeticCuts.plan h.ok

theorem Witness.project (h : Witness pair f) :
    h.plan.source.map (unitAt pair) = (source pair).map (row pair) ∧
    h.plan.target.map (unitAt pair) = (target pair).map (row pair) := by
  have cover := (ScheduleIndex.checked h.ok).1
  change (slots pair).source.map _ = _ ∧ (slots pair).target.map _ = _
  constructor
  · rw [unitAt, ← List.map_map, cover.left]
    simp [slots, ScheduleIndex.ofKeys]
  · rw [unitAt, ← List.map_map, cover.right]
    simp [slots, ScheduleIndex.ofKeys]

def Witness.exactLayout (h : Witness pair f) (ps : List HostPromise)
    (cuts : ∀ w, HostPromise.Worlds ps w → ∀ d n, Nonempty (ProjectedSchedule.Cuts h.plan
      (unitAt pair) (runUnits n) (linkState w d pair.before.ready))) : FixedLayout.Exact ps p q :=
  AlignedScalarRows.exactLayout h.aligned fun w hw d n => by
    rw [← h.project.1, ← h.project.2]
    obtain ⟨c⟩ := cuts w hw d n
    exact ProjectedSchedule.eval n c

theorem Witness.checkpoint (h : Witness pair f) (w : World) (d : Display) (n : Nat)
    (cuts : ProjectedSchedule.Cuts h.plan (unitAt pair) (Machine.runUnits n)
      (linkState w d pair.before.ready)) : beforeJobs w d n p = beforeJobs w d n q :=
  AlignedScalarRows.checkpoint h.aligned w d n (by
    rw [← h.project.1, ← h.project.2]
    exact ProjectedSchedule.machine n cuts)

end EsmSplit.Approaches.Operations.GuardedPlan

end

module

public import Operations.GuardedArithmetic
public import Operations.ProjectedSuffix

public section

namespace EsmSplit.Approaches.Operations.GuardedSuffix

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier ProjectedSuffix AlignedScalarRows

private theorem prefixRuns {src dst : List Nat} {row : Nat → LinkedUnit} {start}
    {effects} (ok : (ScheduleIndex.ofKeys src dst).validate effects = true)
    (g : ArithmeticPrefix.Guards (ArithmeticCuts.plan ok)
      (row ∘ ScheduleIndex.slot (ScheduleIndex.ofKeys src dst).sourceKeys) start) :
    Runs row start src dst := by
  let idx := ScheduleIndex.ofKeys src dst
  have cover := (ScheduleIndex.checked ok).1
  have left : idx.source.map (row ∘ ScheduleIndex.slot idx.sourceKeys) = src.map row := by
    rw [← List.map_map, cover.left]
    simp [idx, ScheduleIndex.ofKeys]
  have right : idx.target.map (row ∘ ScheduleIndex.slot idx.sourceKeys) = dst.map row := by
    rw [← List.map_map, cover.right]
    simp [idx, ScheduleIndex.ofKeys]
  constructor
  · intro w d n
    rw [← left, ← right]
    exact ProjectedSchedule.eval n (g.evalCuts w d n)
  · intro w d n
    rw [← left, ← right]
    exact ProjectedSchedule.machine n (g.machineCuts w d n)

/-- Called after full row alignment. Only the prefix has a schedule index,
effect scan and source guards. Neither runner inspects the suffix for a guard. -/
def checkAligned {p q} (pair : CheckedProbePair p q) (_ : Alignment pair) :
    Except String (PLift (Runs (row pair) pair.before.ready (source pair) (target pair))) := do
  let cut := split (source pair) (target pair)
  let x := ScheduleIndex.ofKeys cut.left cut.right
  let rows := sourceRows pair
  let unitAt := rowAt rows ∘ ScheduleIndex.slot x.sourceKeys
  let effects := ArithmeticCoverage.effects unitAt x.sourceKeys.size
  if ok : x.validate effects then
    let ⟨guards⟩ ← GuardedArithmetic.checkSlots x unitAt pair.before.ready ok
    return ⟨cut.extend (guards.elim fun g => prefixRuns ok g)⟩
  else throw "conflicting schedule"

end EsmSplit.Approaches.Operations.GuardedSuffix
end

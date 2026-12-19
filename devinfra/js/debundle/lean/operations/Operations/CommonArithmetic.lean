module

public import Operations.CommonValidator
public import Operations.GuardedArithmetic

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior ScalarSchedule ScheduleFrontier

variable {p q : Program} {pair : CheckedProbePair p q}

/-- Dense slots are decoded through source occurrence IDs using the lookup
that was built and checked during alignment. -/
def slotRow (prep : PreparedSlots pair) :=
  prep.rows.lookup ∘ ScheduleIndex.slot prep.index.sourceKeys

theorem slotRow_eq (prep : PreparedSlots pair) : slotRow prep = unitAt pair := by
  rw [slotRow, prep.rows.agrees, prep.exactIndex]
  rfl

private theorem fullCuts {x : ScheduleIndex} {row : Nat → LinkedUnit}
    (idx : x = slots pair) (same : row = unitAt pair)
    (h : GuardedPlan.Witness pair (ArithmeticScan.effects row x.sourceKeys.size))
    {ok : x.validate (ArithmeticScan.effects row x.sourceKeys.size) = true}
    (live : Nonempty (ArithmeticPrefix.Guards (ArithmeticCuts.plan ok) row pair.before.ready)) : Cuts h := by
  subst x row
  obtain ⟨g⟩ := live
  exact ⟨fun w d n => ⟨g.evalCuts w d n⟩, fun w d n => ⟨g.machineCuts w d n⟩⟩

def arithmetic (prep : PreparedSlots pair) : Summary pair where
  effect := ArithmeticScan.effects (slotRow prep) prep.index.sourceKeys.size
  finish h := do
    let ⟨live⟩ ← GuardedArithmetic.checkSlots prep.index (slotRow prep) pair.before.ready
      (by rw [show prep.index = slots pair from prep.exactIndex];
          simpa only [prep.exactIndex] using h.ok)
    return ⟨fullCuts prep.exactIndex (slotRow_eq prep) h live⟩

end EsmSplit.Approaches.Operations.CommonValidator

end

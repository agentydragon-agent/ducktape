module

public import Operations.CommonValidator
public import Operations.GuardedArithmetic

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior ScalarSchedule

/-- The source table is computed once by ArithmeticCoverage.effects. The
source-budget checker consumes the successful scan, never a target replay. -/
def arithmetic (pair : CheckedProbePair p q) : Summary pair where
  effect := GuardedArithmetic.effects pair
  finish h := do
    let ⟨live⟩ ← GuardedArithmetic.checkSlots (slots pair) (unitAt pair) pair.before.ready h.ok
    return ⟨by
      obtain ⟨g⟩ := live
      exact ⟨fun w d n => ⟨g.evalCuts w d n⟩, fun w d n => ⟨g.machineCuts w d n⟩⟩⟩

end EsmSplit.Approaches.Operations.CommonValidator

end

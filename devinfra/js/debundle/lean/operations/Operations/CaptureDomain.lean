module

public import Operations.CommonEntry
public import Operations.LegacyHolds
public import Operations.StartupTransfer

public section
namespace EsmSplit.Approaches.Operations.CaptureDomain

open CoreJS CoreJS.LinkedBehavior

/-- Recover the promise domain of both guarantees from the same inspected pair.
An all-outcomes evaluator label alone cannot supply the machine claim. -/
def admitted {p q : Program} (pair : CheckedProbePair p q) (ps : List HostPromise) :
    Except String (PLift (Strength.Holds .allOutcomes (HostPromise.Worlds ps) p q ∧
      ∀ w, HostPromise.Worlds ps w → ∀ d n, beforeJobs w d n p = beforeJobs w d n q)) := do
  let checked ← (checkLinkedMove ps pair true).mapError (·.reason)
  let layout : CheckedSchedule ps p q := ⟨pair, checked.proof⟩
  let .isTrue full := decEq layout.proof.strength .allOutcomes | throw "recursive schedule not exact"
  let some ⟨machine⟩ := layout.checkedFor? | throw "no admitted all-fuel checkpoint"
  return ⟨⟨full ▸ layout.proof.holds, machine.before⟩⟩

/-- A finite observation at one actual checkpoint suffices to rule out the
unconditional result, irrespective of which checker would produce it. -/
def refutes {w : World} (observe : Res w Unit → Bool) (p q : Program) (d : Display) (n : Nat) :
    Option (PLift (¬ Nonempty (CommonValidator.Result p q))) :=
  if different : observe (beforeJobs w d n p) ≠ observe (beforeJobs w d n q) then
    some ⟨fun ⟨cert⟩ => different (congrArg observe (cert.checkpoint w d n))⟩
  else none

end EsmSplit.Approaches.Operations.CaptureDomain
end

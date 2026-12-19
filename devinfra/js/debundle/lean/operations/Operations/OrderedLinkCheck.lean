module

public import Operations.OrderedExecution
public import EsmSplit.CoreJS.LinkedScheduleDifference
public import EsmSplit.CoreJS.UnitMatch

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

/-- The full schedules must agree at the link boundary, including when there are
no executable rows left after filtering inert declarations. -/
def checkLinkBoundary (pair : CheckedProbePair a b) (rows : OrderedMachine.ScheduleRows pair) :
    Except ExactProjectedSwap.ExchangeRefusal (PLift (
      (unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty ∧
      pair.before.ready.region = 0 ∧ SameExports a b)) := do
  let .isTrue empty := (inferInstance : Decidable (rows.before.full.isEmpty = rows.after.full.isEmpty)) |
    throw { reason := "one linked schedule is empty" }
  if exports : exportsMatchFrom pair.before pair.after = true then
    return ⟨by rwa [rows.before.all_eq, rows.after.all_eq], pair.before.ready_root, pair.sameExports exports⟩
  else
    throw { reason := "entry exports do not resolve to the same live cells" }

namespace OrderedLinkCheck

/-- Both consumers use the same structural comparison. An unsupported machine
scope leaves the structural proof intact; it does not certify an execution. -/
def withMachine (pair : CheckedProbePair a b) (rows : OrderedMachine.ScheduleRows pair)
    (ready : pair.before.ready = pair.after.ready) (diagnoseDifference : Bool)
    (finish : HoistedFunctionLink.OrderedLinks a b → Option (PLift (OrderedMachine.Evidence a b)) → α) :
    Except ExactProjectedSwap.ExchangeRefusal α := do
  let ⟨same⟩ ← (compareUnits rows.before.units rows.after.units).mapError fun mismatch =>
    let difference := if diagnoseDifference then some mismatch.get else none
    let reason := "move changes executable source order or captures"
    { reason := (difference.map fun d => s!"{reason} ({d.reason})").getD reason
      scheduleDifference := difference }
  let ⟨fullEmpty, root, exported⟩ ← checkLinkBoundary pair rows
  have links : HoistedFunctionLink.OrderedLinks a b := .checked pair ready root fullEmpty (by
    rwa [← rows.before.active_eq, ← rows.after.active_eq] at same) exported
  return finish links (OrderedMachine.certify links rows)

/-- The ordered evidence already handles empty schedules at zero and active
rows from two ticks. Check one tick against the original, unfiltered heads. -/
def allBefore? (pair : CheckedProbePair p q) (saved : Option (PLift (OrderedMachine.Evidence p q))) :
    Option (PLift (SameScheduleFrom 0 p q)) := do
  let ⟨ev⟩ ← saved
  if start : OrderedMachine.sameStart (unitsOf pair.before.linked) (unitsOf pair.after.linked) then
    return ⟨ev.schedule pair 0 (.inr start)⟩
  else none

/-- Check the actual pair once. Outer failure is a structural refusal;
inner absence means these ordered links do not supply an all-bound machine law. -/
def check (pair : CheckedProbePair p q) (rows : OrderedMachine.ScheduleRows pair)
    (ready : pair.before.ready = pair.after.ready) (diagnoseDifference : Bool) :
    Except ExactProjectedSwap.ExchangeRefusal (Option (PLift (SameExports p q ∧ SameScheduleFrom 0 p q))) :=
  withMachine pair rows ready diagnoseDifference fun links machine =>
    (allBefore? pair machine).map fun cut => ⟨⟨links.sameExports, cut.down⟩⟩

end OrderedLinkCheck
end EsmSplit.Approaches.Operations
end

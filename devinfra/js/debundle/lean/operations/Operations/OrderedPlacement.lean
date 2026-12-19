module

public import Operations.OrderedLinkCheck
public import EsmSplit.CoreJS.LinkWorld

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

/-- An intermediate move can preserve order without a machine rule for
its changed scopes. Check those scopes against the actual schedule rows
once. Only the machine evidence can transfer startup. -/
structure OrderedPlacement (source candidate : Program) where
  links : HoistedFunctionLink.OrderedLinks source candidate
  machine : Option (PLift (OrderedMachine.Evidence source candidate))

/-- Reuse the checked scopes at the requested checkpoint. Only one tick
needs the first actions of the full schedules, including inert rows.
Structural links alone never authorize machine transfer. -/
def OrderedPlacement.before? {p q : Program} (saved : OrderedPlacement p q)
    (pair : CheckedProbePair p q) (fuel : Nat) :
    Option (PLift (∀ w d, beforeJobs w d fuel p = beforeJobs w d fuel q)) :=
  match saved.machine with
  | none => none
  | some ev =>
    if safe : (fuel != 1 || OrderedMachine.sameStart (unitsOf pair.before.linked)
        (unitsOf pair.after.linked)) = true then
      some ⟨ev.down.before pair fuel (fun one => by simpa [one] using safe)⟩
    else none

theorem OrderedPlacement.before?_isSome_iff {p q : Program} (saved : OrderedPlacement p q)
    (pair : CheckedProbePair p q) (fuel : Nat) :
    (saved.before? pair fuel).isSome = true ↔ saved.machine.isSome = true ∧
      (fuel = 1 → OrderedMachine.sameStart (unitsOf pair.before.linked) (unitsOf pair.after.linked) = true) := by
  cases h : saved.machine with
  | none => simp [OrderedPlacement.before?, h]
  | some ev =>
    cases start : OrderedMachine.sameStart (unitsOf pair.before.linked) (unitsOf pair.after.linked) <;>
      by_cases one : fuel = 1 <;> simp [OrderedPlacement.before?, h, start, one]

/-- Compare active statements and their captured cells once, retaining the
optional machine evidence even for callers that only require layout evidence. -/
def checkOrderedPlacement (pair : CheckedProbePair a b) (rows : OrderedMachine.ScheduleRows pair)
    (ready : pair.before.ready = pair.after.ready) (diagnoseDifference : Bool) :
    Except ExactProjectedSwap.ExchangeRefusal (OrderedPlacement a b) :=
  OrderedLinkCheck.withMachine pair rows ready diagnoseDifference OrderedPlacement.mk

end EsmSplit.Approaches.Operations
end

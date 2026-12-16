module

public import Operations.OrderedExecution
public import EsmSplit.CoreJS.StateMatch
public import EsmSplit.CoreJS.UnitMatch

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink OrderedMachine

variable {p q : Program}

/-- Conditions on the full links that remain after comparing executable units.
At zero fuel even an inert declaration distinguishes a nonempty schedule. -/
structure LinkBoundary (pair : CheckedProbePair p q) : Prop where
  empty : (unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty
  root : pair.before.ready.region = 0
  exports : SameExports p q

def checkLinkBoundary (pair : CheckedProbePair p q)
    (units : ScheduleRows pair := scheduleRows pair) : Except String (PLift (LinkBoundary pair)) := do
  let .isTrue empty := (inferInstance : Decidable
      (units.before.full.isEmpty = units.after.full.isEmpty))
    | throw "one linked schedule is empty"
  let .isTrue root := (inferInstance : Decidable (pair.before.ready.region = 0))
    | throw "hoisted linker did not leave the root allocation region"
  if exports : exportsMatchFrom pair.before pair.after = true then
    return ⟨by rwa [units.before.all_eq, units.after.all_eq], root, pair.sameExports exports⟩
  else throw "entry exports do not resolve to the same live cells"

inductive OrderFailure where
  | units
  | link (reason : String)

def OrderFailure.reason : OrderFailure → String
  | .units => "move changes executable source order or captures"
  | .link message => message

/-- Missing scope evidence is different from a proof starting at two ticks.
Only the last case proves machine equality at every bound. Failure of the
first-tick check is not itself a proof of different outcomes. -/
inductive OrderedMachine.Decision (p q : Program) where
  | unsupported
  | fromTwo (ev : OrderedMachine.Evidence p q)
  | allFuel (ev : OrderedMachine.Evidence p q) (same : SameScheduleFrom 0 p q)

/-- Preserve the ordered links even if machine placement is unavailable.
Force the scope and first-tick checks together, only on demand. -/
structure SavedOrder (p q : Program) where
  links : OrderedLinks p q
  machine : Thunk (OrderedMachine.Decision p q)

def SavedOrder.allFuel? (saved : SavedOrder p q) : Option (PLift (SameScheduleFrom 0 p q)) :=
  match saved.machine.get with
  | .allFuel _ same => some ⟨same⟩
  | _ => none

/-- Only a machine comparison covering every bound can certify ordered
placement. Retain the structural links for later export and capture checks. -/
structure ExactOrder (p q : Program) where
  links : OrderedLinks p q
  evidence : OrderedMachine.Evidence p q
  same : SameScheduleFrom 0 p q

def SavedOrder.requireExact (saved : SavedOrder p q) : Except String (PLift (ExactOrder p q)) :=
  match saved.machine.get with
  | .allFuel ev same => .ok ⟨⟨saved.links, ev, same⟩⟩
  | .unsupported => .error "unsupported ordered machine scope"
  | .fromTwo _ => .error "cannot compare the first machine step"

/-- Compare the actual probe links without any host assumption or execution.
The deferred machine decision reuses the very same full and active rows. -/
def checkOrderedPair (pair : CheckedProbePair p q)
    (initial : Option (PLift (pair.before.ready = pair.after.ready)) :=
      StateMatch.probe pair.before.ready pair.after.ready)
    (units : ScheduleRows pair := scheduleRows pair) :
    Except OrderFailure (SavedOrder p q) := do
  let some ⟨ready⟩ := initial | throw (.link "hoisted link states differ")
  let some ⟨same⟩ := sameUnits? units.before.units units.after.units | throw .units
  let ⟨boundary⟩ ← (checkLinkBoundary pair units).mapError OrderFailure.link
  have links : OrderedLinks p q := .checked pair ready boundary.root boundary.empty
    (by rw [← units.before.active_eq, ← units.after.active_eq] at same; exact same) boundary.exports
  return ⟨links, Thunk.mk fun _ =>
    match OrderedMachine.certify links pair.before pair.after units.before units.after with
    | none => .unsupported
    | some ⟨ev⟩ =>
      match (ev.schedule pair).allFuel? pair ready boundary.empty units with
      | none => .fromTwo ev
      | some ⟨all⟩ => .allFuel ev all⟩

end EsmSplit.Approaches.Operations

end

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

/- Store the facts for this particular pair: the existential witness in
`OrderedLinks` need not expose the links used by the caller. -/
structure CheckedOrder (pair : CheckedProbePair p q) : Prop where
  links : OrderedLinks p q
  ready : pair.before.ready = pair.after.ready
  boundary : LinkBoundary pair

/-- Compare the actual probe links, without any host assumption, exchange
script or execution. Placement can reuse its link-state comparison. -/
def checkOrderedPair (pair : CheckedProbePair p q)
    (initial : Option (PLift (pair.before.ready = pair.after.ready)) :=
      StateMatch.probe pair.before.ready pair.after.ready)
    (units : ScheduleRows pair := scheduleRows pair) :
    Except OrderFailure (PLift (CheckedOrder pair)) := do
  let some ⟨ready⟩ := initial | throw (.link "hoisted link states differ")
  let some ⟨same⟩ := sameUnits? units.before.units units.after.units | throw .units
  let ⟨boundary⟩ ← (checkLinkBoundary pair units).mapError OrderFailure.link
  return ⟨.checked pair ready boundary.root boundary.empty
    (by rw [← units.before.active_eq, ← units.after.active_eq] at same; exact same) boundary.exports, ready, boundary⟩

def checkOrderedLinks (pair : CheckedProbePair p q)
    (initial : Option (PLift (pair.before.ready = pair.after.ready)) :=
      StateMatch.probe pair.before.ready pair.after.ready) :
    Except OrderFailure (PLift (OrderedLinks p q)) := do
  let ⟨checked⟩ ← checkOrderedPair pair initial
  return ⟨checked.links⟩

/-- An unsupported scope gives no machine certificate. Otherwise retain the
two-tick schedule even when the first tick prevents an all-fuel proof. -/
def CheckedOrder.machine? {pair : CheckedProbePair p q} (checked : CheckedOrder pair)
    (units : ScheduleRows pair := scheduleRows pair) :
    Option (PLift (OrderedMachine.Evidence p q) × Option (PLift (SameScheduleFrom 0 p q))) := do
  let some ⟨ev⟩ := OrderedMachine.certify checked.links pair.before pair.after units.before units.after | none
  let same := ev.schedule pair
  return (⟨ev⟩, same.allFuel? pair checked.ready checked.boundary.empty units)

/-- Keep the order tag and the same checked links even if the first tick
distinguishes the programs. Force scope compatibility only for the final layout. -/
structure SavedOrder (p q : Program) where
  links : OrderedLinks p q
  machine : Thunk (Option (PLift (OrderedMachine.Evidence p q) × Option (PLift (SameScheduleFrom 0 p q))))

def CheckedOrder.save {pair : CheckedProbePair p q} (checked : CheckedOrder pair)
    (units : ScheduleRows pair := scheduleRows pair) : SavedOrder p q :=
  ⟨checked.links, Thunk.mk fun _ => checked.machine? units⟩

def SavedOrder.allFuel? (saved : SavedOrder p q) : Option (PLift (SameScheduleFrom 0 p q)) :=
  saved.machine.get.bind Prod.snd

end EsmSplit.Approaches.Operations

end

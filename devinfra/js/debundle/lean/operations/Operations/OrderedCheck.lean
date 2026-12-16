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

def checkLinkBoundary (pair : CheckedProbePair p q) : Except String (PLift (LinkBoundary pair)) := do
  let .isTrue empty := (inferInstance : Decidable
      ((unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty))
    | throw "one linked schedule is empty"
  let .isTrue root := (inferInstance : Decidable (pair.before.ready.region = 0))
    | throw "hoisted linker did not leave the root allocation region"
  if exports : exportsMatchFrom pair.before pair.after = true then
    return ⟨empty, root, pair.sameExports exports⟩
  else throw "entry exports do not resolve to the same live cells"

inductive OrderFailure where
  | units
  | link (reason : String)

def OrderFailure.reason : OrderFailure → String
  | .units => "move changes executable source order or captures"
  | .link message => message

/-- Compare the actual probe links, without any host assumption, exchange
script or execution. Placement can reuse its link-state comparison. -/
def checkOrderedLinks (pair : CheckedProbePair p q)
    (initial : Option (PLift (pair.before.ready = pair.after.ready)) :=
      StateMatch.probe pair.before.ready pair.after.ready) :
    Except OrderFailure (PLift (OrderedLinks p q)) := do
  let some ⟨ready⟩ := initial | throw (.link "hoisted link states differ")
  let some ⟨same⟩ := sameUnits? (active pair.before) (active pair.after) | throw .units
  let ⟨boundary⟩ ← (checkLinkBoundary pair).mapError OrderFailure.link
  return ⟨.checked pair ready boundary.root boundary.empty same boundary.exports⟩

end EsmSplit.Approaches.Operations

end

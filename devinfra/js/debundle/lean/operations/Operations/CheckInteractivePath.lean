module

public import Operations.InteractivePath

@[expose] public section

namespace EsmSplit.Approaches.Operations.InteractivePath

open CoreJS CoreJS.LinkedBehavior CoreJS.InteractivePath CoreJS.InteractivePath.Schedule

/-- Locate the read in the linked schedule, keeping the actual prefix, scope and
remaining rows as witnesses for the production path. -/
def LinkedPath.readCall (link : CheckedLink p w d) (n skip gap : Nat) :
    Except String (LinkedPath p w d (n+2)) := do
  let rows := unitsOf link.linked
  match shape : rows.drop skip with
  | (id, .decl .const dest (.get base (.str (.text key))), env) :: rest =>
    match ran : Machine.runUnits (n+2) (rows.take skip) link.ready with
    | .ok () prior =>
      let ⟨a, hit⟩ ← MachineCallBoundary.findRead (n+2) env dest base key {prior with region := id+1}
      return LinkedPath.fromRead link a ((List.take_append_drop skip rows).symm.trans
        (congrArg (rows.take skip ++ ·) shape)) ran hit gap
    | _ => throw "read prefix did not complete"
  | _ => throw "expected a literal-key const read"

/-- Check the admissible replies on independently reached paths and observe the
live entry exports. Equal names at different cells do not suffice. -/
def CheckedPaths.check (left : LinkedPath p w d fuel) (right : LinkedPath q w d fuel)
    (depth : Nat) (answers : Event → List Reply) (globals : List Val) (compare : Compare w) :
    Except String (CheckedPaths p q w d fuel answers globals) := do
  match hs : exports w p, ht : exports w q with
  | some names, some ns =>
    let .isTrue same := (inferInstance : Decidable (names.Perm ns)) | throw "changed entry bindings"
    let ⟨pair⟩ ← CoreJS.InteractivePath.check compare (protocol answers globals (names.map Prod.snd))
      depth left.tree right.tree
    return ⟨left, right, names, hs, ⟨ns, ht, same⟩, pair⟩
  | _, _ => throw "entry did not link"

end EsmSplit.Approaches.Operations.InteractivePath

end

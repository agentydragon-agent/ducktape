module

import Operations.GraphRealization
import Operations.InertCrossing
import Operations.ScalarStartup
public import Operations.ScalarSchedule
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows

private def scopeCell (linked : List (Module × Env)) (owner name : String) : Except String Addr := do
  let some (_, env) := linked.find? (fun p => p.1.name == owner) | throw s!"missing {owner}"
  let some addr := env.vars.lookup name | throw s!"missing {name} in {owner}"
  return addr

private def checkPair (pair : CheckedProbePair p q) (expected : List Nat) : Except String Unit := do
  unless source pair == [0,1,2,3,4] && target pair == expected do throw "wrong DFS row IDs"
  unless exportsMatchFrom pair.before pair.after do throw "entry exports changed"
  -- The facade's public initial and all named imports, including both back-edge
  -- captures, resolve to the original declarations, even in the early traversal.
  for (owner, names) in [(q.entry, ["initial"]), ("main/state.mjs", ["seed"]),
      ("main/helpers.mjs", ["state"]), ("main/startup.mjs", ["seed", "lazy"])] do
    for name in names do
      unless (← scopeCell pair.after.linked owner name) == (← scopeCell pair.before.linked p.entry name) do
        throw s!"{owner} redirected {name}"
  let actual := targetRows pair
  let common := (target pair).map (row pair)
  unless (sameUnits? actual common).isSome do throw "row identity, syntax or free cells changed"
  let ⟨alignment⟩ ← AlignedScalarRows.check pair
  have _allBounds := alignment.right.machine (w := World.probe)
  match ScalarSchedule.check pair with
  | .error "conflicting schedule" => pure ()
  | .error why => throw s!"unexpected first obligation: {why}"
  | .ok _ => throw "expected the scalar scan to refuse the crossing"
  let blocked := if expected.head? == some 0 then 2 else 1
  let effect := fun i => ScalarSchedule.effect (row pair i)
  let prefixOK := fun n => ScheduleFrontier.scan effect (ScalarSchedule.rank pair) {} ((source pair).take n)
  unless prefixOK blocked && !prefixOK (blocked+1) && (effect blocked).isNone do
    throw s!"expected the first barrier refusal at original row {blocked}"
  if blocked == 2 then
    let ⟨witness⟩ ← InertCrossing.check pair
    let exact := witness.exactLayout [.ecmascript]
    have _all := exact.allOutcomes
    let normal ← ScalarStartup.source p []
    have _normal := ScalarStartup.transfer exact normal (witness.checkpoint _ _ _)
  else
    let .error "changed non-inert order" := InertCrossing.check pair | throw "accepted the early seed read"
  let unsupported := (actual.zip common).filter fun (a,b) =>
    !(a.env == b.env || OrderedMachine.supported a.stmt)
  unless unsupported.map (·.1.id) == [2,3] do throw s!"unexpected unsupported rows {unsupported.map (·.1.id)}"
  for (a,b) in unsupported do
    let .isTrue idle := decEq a.stmt.inert true | throw "expected a hoisted declaration"
    have _law := inertScope (w := World.probe) idle 1 a.env b.env

public def main (args : List String) : IO Unit := do
  let [src, dir, early] := args | throw (IO.userError "expected original, staged directory and counterfactual entry")
  let entry := "mediated.mjs"
  let parsed ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile src))
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let original ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  -- Fixed authored source ordinals; the independent decoder gets all statements,
  -- exports and ordered imports from disk, and checks the original closure sites.
  let owners : List (String × List Nat) :=
    [(entry, []), ("main/state.mjs", [1]), ("main/helpers.mjs", [0,2]), ("main/startup.mjs", [3,4])]
  let shape : Program := ⟨entry, owners.map fun (name, ids) =>
    ⟨name, [], ids.map (fun i => (i, .expr .undef)), []⟩⟩
  for (first, order) in [(false, [0,2,1,3,4]), (true, [1,0,2,3,4])] do
    let mut files : ESTree.Files := {}
    for (name, _) in owners do
      let path := if first && name == entry then System.FilePath.mk early else (System.FilePath.mk dir) / name
      let ast ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile path))
      files := files.insert name ast.program
    let decoded ← IO.ofExcept (ConstructedOutput.decodeConstructedOutput files shape input.profile
      (some (GraphRealization.originals input)) [entry])
    let installed ← IO.ofExcept (LinkedInput.installTemplates decoded original.templates)
    let pair ← IO.ofExcept (checkProbePair original.installed installed)
    IO.ofExcept (checkPair pair order)

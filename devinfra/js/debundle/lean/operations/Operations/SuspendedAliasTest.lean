module

import Operations.ScalarAuthored
import Operations.ScalarSchedule
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def stateName := "main/state.mjs"
private def writer := "main/writer.mjs"
private def reader := "main/reader.mjs"

-- The starting six rows include both hoisted declarations. Retain their actual
-- statements, original IDs and the names of the bindings crossing each boundary.
private def candidate (g : GraphState) (requests : List String) : Except String Program := do
  let [m] := g.before.modules | throw "expected one source module"
  let [seed,alias,write,read,writing,result] := m.body | throw "expected six source rows"
  let borrow := fun path name => CoreJS.Import.mk path [(name,name)]
  let mods : List CoreJS.Module := [
    ⟨m.name, requests.map fun path => if path == reader then borrow reader "result" else ⟨path, []⟩,
      [], m.exports⟩,
    ⟨stateName, [], [seed,alias,write,read], [("write","write"),("read","read")]⟩,
    ⟨writer, [borrow stateName "write"], [writing], []⟩,
    ⟨reader, [borrow stateName "read"], [result], [("result","result")]⟩]
  LinkedInput.installTemplates ⟨m.name, mods⟩ g.templates

private def settledResult (p : Program) : IO Val := do
  let src ← IO.ofExcept (ScalarStartup.source p [] 256)
  unless src.evaluated.jobs.size == 2 && src.final.jobs.isEmpty do
    throw (IO.userError "expected two queued resumptions followed by a normal drain")
  let api ← IO.ofExcept (EntryExports.resolve p.entry src.linked.linked)
  let some addr := api.lookup "result" | throw (IO.userError "missing result binding")
  let .ok (.obj promise) _ := readCell addr src.evaluated | throw (IO.userError "missing result promise")
  let some (.fulfilled v) := (src.final.objAt promise).bind Obj.promise | throw (IO.userError "unsettled result")
  return v

private def checkPair {p q} (pair : CheckedProbePair p q) (early : Bool) : IO Unit := do
  let ids := AlignedScalarRows.source pair
  unless ids == [0,1,2,3,4,5] && AlignedScalarRows.target pair ==
      (if early then [0,1,2,3,5,4] else ids) do throw (IO.userError "wrong linked launch order")
  let ⟨_⟩ ← IO.ofExcept (AlignedScalarRows.check pair)
  if early then
    let effect := fun i => ScalarSchedule.effect (AlignedScalarRows.row pair i)
    let rank := ScalarSchedule.rank pair
    unless (effect 4).isNone && (effect 5).isNone && rank 4 == 6 && rank 5 == 5 &&
        ScheduleFrontier.scan effect rank {} (ids.take 5) do throw (IO.userError "wrong first barrier")
    let .error "conflicting schedule" := ScalarSchedule.check pair
      | throw (IO.userError "advanced the reader across the writer launch")
  else
    let ⟨hit⟩ ← IO.ofExcept (ScalarSchedule.check pair)
    let full := hit.exactLayout [.ecmascript]
    let src ← IO.ofExcept (ScalarStartup.source p [] 256)
    have _ := full.allOutcomes
    have _ := ScalarStartup.transfer full src (hit.checkpoint ScalarStartup.world [] 256)
  unless (← settledResult q) == .num (if early then 34 else 7) do
    throw (IO.userError "wrong fulfilled result after FIFO drain")

public def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "expected source file")
  let root := (System.FilePath.mk path).parent.getD "."
  let text ← IO.FS.readFile path
  for (early, config) in [(false, "safe.yaml"), (true, "early.yaml")] do
    let tree ← AuthoredSpec.loadTree (root / config) (root / "modules")
    let (input, spec) ← IO.ofExcept (ScalarAuthored.inputs ⟨text,tree⟩ "entry.mjs")
    let origin ← IO.ofExcept (SelectorResolution.certifyWithOrigins input "entry.mjs" spec)
    let steps ← IO.ofExcept (Resolved.steps input [origin.checked.chunk] [] [])
    let op := Resolved.Step.batch steps
    let .batch moves [(entry, imports)] .checked := op | throw (IO.userError "expected fully declared batch")
    let owners := moves.map fun m => (m.source, m.target, m.units, m.importOrder.order)
    unless entry == "entry.mjs" && owners == [(entry,stateName,[0,1,2,3],[]),
        (entry,writer,[4],[stateName]), (entry,reader,[5],[stateName])] do throw (IO.userError "changed authored owners")
    let g ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
    let q ← IO.ofExcept (candidate g imports)
    checkPair (← IO.ofExcept (checkProbePair g.installed q)) early
    -- Cross-check with the production batch only after the independent verdict.
    match g.apply op [] with
    | .ok final =>
      unless !early && (SyntaxMatch.programEq final.layout.installed q).isSome &&
          final.layout.strength == .allOutcomes do throw (IO.userError "legacy accepted a different candidate")
    | .error why =>
      unless early && why.scheduleFailure.isSome do throw (IO.userError why.reason)

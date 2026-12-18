module

import Operations.ScalarAuthored
import Operations.ScalarSchedule
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def stateName := "main/state.mjs"
private def writer := "main/writer.mjs"
private def reader := "main/reader.mjs"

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
    let rank := fun i => (AlignedScalarRows.target pair).idxOf i + 1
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

-- Inspect live exports and the new validator before resuming the legacy check.
private def checkAttempt {g : GraphState} (attempt : BatchAttempt g) (early : Bool) : IO Unit := do
  let pair := attempt.pair
  let original ← IO.ofExcept (EntryExports.resolve g.entry pair.before.linked)
  let candidate ← IO.ofExcept (EntryExports.resolve g.entry pair.after.linked)
  unless original.map Prod.fst == ["result"] && original == candidate do
    throw (IO.userError "result does not refer to the same public cell")
  have _ := attempt.entryExports
  have _ : PreservesPublicExports g.before.modules g.installed attempt.candidate := @attempt.publicExports
  checkPair pair early
  match attempt.resume.get with
  | .ok level =>
    unless !early && level == .allOutcomes do throw (IO.userError "unexpected legacy acceptance")
  | .error why =>
    unless early && why.scheduleFailure.isSome do throw (IO.userError why.reason)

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
    let inspect := fun retain => (g.inspectBatch [] moves [(entry, imports)] .checked retain).mapError (·.reason)
    let plain ← IO.ofExcept (inspect false)
    checkAttempt plain early
    -- All requests are declared. Inspecting the retained attempt should therefore
    -- produce the same program whether or not production would try it.
    let retained ← IO.ofExcept (inspect true)
    unless (SyntaxMatch.programEq plain.program retained.program).isSome &&
        (SyntaxMatch.programEq plain.candidate retained.candidate).isSome do
      throw (IO.userError "retaining requests changed a fully declared candidate")
    checkAttempt retained early

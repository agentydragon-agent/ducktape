module

import Operations.ScalarAuthored
import Operations.PreparedReadback
import Operations.ScalarSchedule
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles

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
  match attempt.resume.get with
  | .ok level =>
    unless !early && level == .allOutcomes do throw (IO.userError "unexpected legacy acceptance")
  | .error why =>
    let some failure := why.scheduleFailure | throw (IO.userError why.reason)
    let some (.initializerMayThrowAhead 5 _) := failure.obligationCode | throw (IO.userError why.reason)
    unless early && failure.crossedUnits.map (·.id) == [4] do throw (IO.userError why.reason)

-- Emit only the settled parts from this inspection. Read back before rename:
-- even a deliberately refused launch order gets a physical check.
private def stage {g : GraphState} {existing moves imports order retain attempt}
    (inspected : g.inspectBatch existing moves imports order retain = .ok attempt)
    (input : GraphInput) (early : Bool) (root : System.FilePath) : IO Unit := do
  have ⟨installed, _, _⟩ := GraphState.inspectBatch_checked inspected
  have ⟨_, _fromPlan⟩ := GraphState.inspectBatch_parts inspected
  let outputs ← attempt.parts.toList.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      g.nodes part.file.source (some part.file.name) part.renames.display)
    return ({ programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames } : OutputPart)
  let verdict ← certifyOutput (α := Unit) outputs (root / "out") (root / "work") fun tree => do
    let ⟨physical⟩ ← IO.ofExcept (PreparedReadback.check input g attempt.parts attempt.program tree)
    let read := reinstall (GraphRealization.decode input (PreparedReadback.view g attempt.parts) tree) g.templates
    match found : read with
    | .error why => throw (IO.userError why)
    | .ok reread =>
      have same : reread = attempt.candidate := Except.ok.inj (found.symm.trans (physical.installed installed))
      -- Both validators now refer to the installation recovered from the callback.
      let pair : CheckedProbePair g.installed reread := same.symm ▸ attempt.pair
      checkPair pair early
      checkAttempt attempt early
      return if early then .error "refused launch order" else .ok ()
  match early, verdict with
  | true, .error "refused launch order" => pure ()
  | false, .ok () => pure ()
  | _, .error why => throw (IO.userError why)
  | _, _ => throw (IO.userError "unexpected promotion")
  unless (← (root / "out").pathExists) == !early do throw (IO.userError "wrong staging result")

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
    match plain : g.inspectBatch [] moves [(entry, imports)] .checked false with
    | .error why => throw (IO.userError why.reason)
    | .ok first =>
      IO.FS.withTempDir (stage plain input early)
      match kept : g.inspectBatch [] moves [(entry, imports)] .checked true with
      | .error why => throw (IO.userError why.reason)
      | .ok retained =>
        unless (SyntaxMatch.programEq first.program retained.program).isSome &&
            (SyntaxMatch.programEq first.candidate retained.candidate).isSome do
          throw (IO.userError "retaining requests changed a fully declared candidate")
        IO.FS.withTempDir (stage kept input early)

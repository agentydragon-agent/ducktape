module

import Operations.AttemptComparison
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

-- Inspect live exports and the new validator before resuming the legacy check.
private def checkAttempt {g : GraphState} {existing moves imports order retain attempt}
    (seen : g.inspectBatch existing moves imports order retain = .ok attempt)
    (read : Except String Program) (_ : read = .ok attempt.candidate) (early : Bool) : IO Unit := do
  let pair := attempt.pair
  let row := AttemptComparison.ofInspection seen
  unless row.retain == retain do throw (IO.userError "wrong retention flag")
  let original ← IO.ofExcept (EntryExports.resolve g.entry pair.before.linked)
  let candidate ← IO.ofExcept (EntryExports.resolve g.entry pair.after.linked)
  unless original.map Prod.fst == ["result"] && original == candidate do
    throw (IO.userError "result does not refer to the same public cell")
  have _ := attempt.entryExports
  have _ : PreservesPublicExports g.before.modules g.installed attempt.candidate := @attempt.publicExports
  match row.legacy, row.scalar with
  | .ok level, .ok scalar =>
    IO.println s!"retain={row.retain}: legacy={level.label}; scalar={scalar.label}"
    unless !early && level == .allOutcomes && scalar == level do throw (IO.userError "unexpected legacy acceptance")
  | .error why, .error "conflicting schedule" =>
    let some failure := why.scheduleFailure | throw (IO.userError why.reason)
    let some (.initializerMayThrowAhead 5 _) := failure.obligationCode | throw (IO.userError why.reason)
    IO.println s!"retain={row.retain}: legacy={failure.obligation}; scalar=conflicting schedule (reader 5 crosses writer 4)"
    unless early && failure.crossedUnits.map (·.id) == [4] do throw (IO.userError why.reason)
  | _, _ => throw (IO.userError "unexpected verdict difference")

-- Emit only the settled parts from this inspection. Read back before rename:
-- even a deliberately refused launch order gets a physical check.
private def stage {g : GraphState} {moves imports first kept}
    (plain : g.inspectBatch [] moves imports .checked false = .ok first)
    (forced : g.inspectBatch [] moves imports .checked true = .ok kept)
    (input : GraphInput) (early : Bool) (root : System.FilePath) : IO Unit := do
  have ⟨installed, _, _⟩ := GraphState.inspectBatch_checked plain
  have ⟨_, _firstPlan⟩ := GraphState.inspectBatch_parts plain
  have ⟨_, _forcedPlan⟩ := GraphState.inspectBatch_parts forced
  let some ⟨_sameProgram⟩ := SyntaxMatch.programEq first.program kept.program |
    throw (IO.userError "retention changed the prepared program")
  let some ⟨same⟩ := SyntaxMatch.programEq first.candidate kept.candidate |
    throw (IO.userError "retention changed the installation")
  let order := if early then [stateName,reader,writer] else [stateName,writer,reader]
  let expected : List (String × List Nat × List String) :=
    [(g.entry, [], order), (stateName,[0,1,2,3],[]), (writer,[4],[stateName]), (reader,[5],[stateName])]
  let owners := first.candidate.modules.map fun m => (m.name, m.body.map Prod.fst, (m.imports.map (·.source)).eraseDups)
  unless imports == [(g.entry, order)] do throw (IO.userError "wrong entry request order")
  unless decide (owners.Perm expected) do throw (IO.userError s!"wrong installed owners or requests: {owners}")
  unless first.program.evalOrder == kept.program.evalOrder do throw (IO.userError "different retry order")
  -- apply is the production selector. An all-outcomes plain hit stops immediately;
  -- after a refusal, equal evaluation orders suppress the retained schedule check.
  match g.apply (.batch moves imports .checked) [], first.resume.get with
  | .ok selected, .ok strength =>
    unless !early && strength == .allOutcomes && selected.layout.strength == strength &&
        (SyntaxMatch.programEq selected.layout.installed first.candidate).isSome do
      throw (IO.userError "unexpected chosen plan or strength")
  | .error actual, .error why =>
    unless early && actual.reason == why.reason && actual.scheduleFailure == why.scheduleFailure do
      throw (IO.userError "expected the plain refusal")
  | _, _ => throw (IO.userError "production disagrees with plain attempt")
  let outputs ← first.parts.toList.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      g.nodes part.file.source (some part.file.name) part.renames.display)
    return ({ programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames } : OutputPart)
  let verdict ← certifyOutput (α := Unit) outputs (root / "out") (root / "work") fun tree => do
    let ⟨physical⟩ ← IO.ofExcept (PreparedReadback.check input g first.parts first.program tree)
    let read := reinstall (GraphRealization.decode input (PreparedReadback.view g first.parts) tree) g.templates
    -- The decoder equality comes from the physical check: do not execute it a second time.
    have left : read = .ok first.candidate := physical.installed installed
    have right : read = .ok kept.candidate := left.trans (congrArg Except.ok same)
    checkAttempt plain read left early
    checkAttempt forced read right early
    checkPair first.pair early
    let .num result ← settledResult first.candidate | throw (IO.userError "expected numeric fulfillment")
    unless result == (if early then 34 else 7) do throw (IO.userError "wrong fulfilled result after FIFO drain")
    let gate := if early then "same evaluation order after plain refusal" else "plain all-outcomes acceptance"
    IO.println s!"owners/requests={owners}; two jobs drained; result={result}; retained check skipped: {gate}"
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
      match kept : g.inspectBatch [] moves [(entry, imports)] .checked true with
      | .error why => throw (IO.userError why.reason)
      | .ok retained =>
        IO.FS.withTempDir (stage plain kept input early)

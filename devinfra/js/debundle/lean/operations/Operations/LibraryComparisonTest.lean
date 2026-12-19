module

import EsmSplit.CoreJS.SyntaxMatch
import all Operations.CommonEntry
import Operations.AttemptComparison
import Operations.FreshGlobal
import Operations.GraphTrace
import Operations.OperationLog
import Operations.LibraryBatch
import Operations.Receipt
import Operations.SelectorReadback
import Hash.Sha256.Fast
import Hash.Sha256.Hex

open EsmSplit.Approaches.Operations CoreJS CoreJS.LinkedBehavior AlignedScalarRows Lean

/-- Recover the actual certified chunk: the first-batch pilot retained the
resolved steps but not the placement used by sourceOrder?. Reuse its parsed
file, and check that converting the recovered chunk gives the same request. -/
private def chunkFor (input : LibraryBatch.Input) (entry spec : System.FilePath) : IO Resolved.ChunkPlacement := do
  let s := input.initial
  let [part] := s.parts.toList | throw (IO.userError "expected a single complete entry")
  let tree ← AuthoredSpec.loadTree (spec / "config.yaml") (spec / "modules")
  let chunk := tree.config.mainChunkId
  let files ← discover part.file [] (entry.parent.getD ".") false [s.entry] (HostPromise.importMetaAbsentKeys s.promises)
  let files := { files with repeatSelections := true }
  let modules := tree.modules.map fun m =>
    ({path := m.path, canonicalPath := some m.canonicalPath, spec := m.contents} : SelectorCandidates.ModuleSpec)
  let digest := Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 part.file.source.toUTF8)
  let args : SelectorCandidates.ChunkProgram := {
    chunk, modules, program := part.file.ast, sourceSha256 := some digest
    importOrder := (tree.config.importOrder.toList.lookup chunk).getD #[]
    chunkImports := tree.config.chunkImports.toList.lookup chunk
    mode := (tree.config.unassignedMode.toList.lookup chunk).getD .inlineInEntry }
  let (mods, placement, matched) ← IO.ofExcept ((SelectorResolution.resolveWithHelpers files s.entry args).mapError (·.reason))
  let checked ← IO.ofExcept (SelectorResolution.certify files mods {chunk, file := s.entry, placement} matched)
  let steps ← IO.ofExcept (Resolved.steps files [checked.chunk] [⟨chunk, s.entry⟩] [])
  unless steps.map Resolved.Step.toJson == input.steps.map Resolved.Step.toJson do
    throw (IO.userError "recovered placement changed resolved steps")
  return checked.chunk

private structure ReferenceOptions where
  host : HostPromises := {}
  realm : Option ErrorRealmSnapshot := none
  compile : Bool := false
  fresh : List String := []
  absent : List String := []

private def options (o : ReferenceOptions) : List String → Except String ReferenceOptions
  | [] => pure o
  | "--host-promise" :: id :: rest => do options {o with host := ← o.host.add (← HostPromise.ofId id)} rest
  | "--reference-error-realm" :: "node" :: rest => options {o with realm := some .node} rest
  | "--reference-string-compilation" :: rest => options {o with compile := true} rest
  | "--reference-fresh-global" :: key :: rest => options {o with fresh := o.fresh ++ [key]} rest
  | "--reference-absent-global" :: key :: rest => options {o with absent := o.absent ++ [key]} rest
  | other => throw s!"unsupported comparison flags: {other}"

private def ReferenceOptions.world (o : ReferenceOptions) : World :=
  let base := referenceWorld o.host.given o.realm o.compile
  if o.fresh.isEmpty && o.absent.isEmpty then base else FreshGlobal.without (FreshGlobal.world base o.fresh) o.absent

/-- Project the same summary on a refusal to locate its first rejected prefix.
The equation below checks this diagnostic against the pinned entry point. -/
private def diagnosticSummary (pair : CheckedProbePair p q) : CommonValidator.Summary pair :=
  let cut := ProjectedSuffix.split (AlignedScalarRows.source pair) (AlignedScalarRows.target pair)
  let n := cut.left.length
  match (List.range n).find? (fun i => match (ScalarSchedule.unitAt pair i).stmt with
    | .decl .const _ (.call (.var _) []) => true
    | _ => false) with
  | some c => ReachedCallInterval.prepareAt pair c
  | none => CommonValidator.arithmeticPrefix pair n

private theorem diagnostics_match (pair : CheckedProbePair p q) :
    CommonValidator.check pair = CommonValidator.checkWith pair (fun _ => diagnosticSummary pair) := rfl

private def compareAttempt {s : GraphState} (a : BatchAttempt s) (retain : Bool) : AttemptComparison.Row :=
  let motion := (CommonValidator.check a.pair).map fun proof =>
    have _all := (proof.exactLayout s.promises).allOutcomes
    have _checkpoint := proof.checkpoint
    Strength.allOutcomes
  ⟨retain, a.resume.get, motion⟩

/-- First rejected prefix of the actual scalar scan; then identify a prior
slot that would suffice on its own to reject the same row. -/
private def crossing (x : ScheduleFrontier.ScheduleIndex) (effect : Nat → ScheduleFrontier.Effect)
    (location : Nat → Json) : Option Json := Id.run do
  let mut f : ScheduleFrontier.Frontier := {}
  for i in x.source do
    let r := x.rank i
    let e := effect i
    unless ScheduleFrontier.allowed f r e do
      let prior := (List.range i).find? fun j =>
        !ScheduleFrontier.allowed (ScheduleFrontier.advance {} (x.rank j) (effect j)) r e
      let describe := fun j => Json.mkObj [
        ("occurrence", location (ScheduleFrontier.ScheduleIndex.slot x.sourceKeys j)),
        ("barrier", toJson (effect j).isNone)]
      return some (Json.mkObj [("earlier", toJson (prior.map describe)), ("current", describe i)])
    f := ScheduleFrontier.advance f r e
  return none

private def rowJson {s : GraphState} (a : BatchAttempt s) (v : AttemptComparison.Row) : Json :=
  let src := sourceRows a.pair
  let dst := targetRows a.pair
  let agree := match v.legacy, v.scalar with
    | .ok x, .ok y => x == y
    | .error _, .error _ => true
    | _, _ => false
  let location (id : Nat) := Json.mkObj [
    ("id", toJson id), ("source", toJson (src.findIdx? (·.id == id))), ("target", toJson (dst.findIdx? (·.id == id)))]
  let evidence : Option Json := match v.legacy with
    | .ok _ => none
    | .error e => e.scheduleFailure.map fun f => Json.mkObj [
        ("units", toJson (f.namedUnits.map fun u => u.id)),
        ("code", toJson (f.obligationCode.map (·.label))),
        ("exact", toJson f.exactExchange), ("obligation", toJson f.obligation)]
  Json.mkObj [
    ("legacyCause", toJson evidence),
    ("scalarCrossing", toJson (match v.scalar with
      | .error "conflicting schedule" => crossing (ScalarSchedule.slots a.pair) (diagnosticSummary a.pair).effect location
      | _ => none)),
    ("retain", toJson v.retain), ("agree", toJson agree),
    ("legacy", toJson (match v.legacy with | .ok x => x.label | .error e => e.reason)),
    ("scalar", toJson (match v.scalar with | .ok x => x.label | .error e => e)),
    ("rows", toJson [src.length, dst.length]), ("sameOrder", toJson (ids src == ids dst))]

private structure Phase where
  attempts : List Json
  retry : String
  candidates : List (Bool × Program)
  request : Operation

/-- Retention is a planning flag. Compare its motion verdict only if the
ordinary selector actually gets past both the strength and module-order guards. -/
private def phase (s : GraphState) (existing : List String) (request : Operation) : IO Phase := do
  let .batch moves imports order := request | throw (IO.userError "expected an atomic batch")
  match s.inspectBatch existing moves imports order false with
  | .error why => throw (IO.userError s!"plain preparation: {why.reason}")
  | .ok a =>
    let v := compareAttempt a false
    let plain : Phase := ⟨[rowJson a v], "plain all-outcomes", [(false, a.candidate)], request⟩
    if v.legacy.toOption == some .allOutcomes then return plain
    if order == .preserve then return {plain with retry := "preserve order"}
    match s.inspectBatch existing moves imports order true with
    | .error why => throw (IO.userError s!"retained preparation: {why.reason}")
    | .ok b =>
      if a.program.evalOrder == b.program.evalOrder then return {plain with retry := "same module order"}
      let w := compareAttempt b true
      return ⟨plain.attempts ++ [rowJson b w], "reached", plain.candidates ++ [(true, b.candidate)], request⟩

private def Phase.json (p : Phase) (name : String) :=
  Json.mkObj [("proposal", toJson name), ("retention", toJson p.retry), ("attempts", toJson p.attempts)]

private def refused (phases : List Json) (r : Refusal) :=
  Json.mkObj [("phases", toJson phases), ("winner", Json.null), ("retain", Json.null),
    ("checks", Json.arr #[]), ("refusal", toJson r.reason)]

private def trace (input : LibraryBatch.Input) (entry spec : System.FilePath) (o : ReferenceOptions) : IO Json := do
  let s := input.initial
  let p ← phase s input.existing (Resolved.Step.batch input.steps)
  let ordinary := SelectorReadback.execute s input.existing false input.steps
  let exact := ordinary.toOption.any fun r => r.1.state.startupUnits == s.startupUnits
  let mut phases := [p.json "ordinary"]
  let mut candidates := [("ordinary", p)]
  let result ← if exact then pure ordinary else do
    let chunk ← chunkFor input entry spec
    if let some (proposal, _) := Resolved.sourceOrder? s input.existing [chunk] input.steps then
      let q ← phase s input.existing (Resolved.Step.batch [proposal])
      phases := phases ++ [q.json "source-order"]
      candidates := candidates ++ [("source-order", q)]
    pure (SelectorReadback.executePreferred s input.existing false [chunk] input.steps)
  let (run, _) ← match result with
    | .ok selected => pure selected
    | .error e => return refused phases e.refusal
  let checks := Receipt.checks (Receipt.index input.steps) false run.steps.toList
  let [check] := checks | throw (IO.userError "expected one selected motion check")
  let winners := candidates.flatMap fun (name, ph) =>
    if Receipt.requestJson ph.request != Receipt.requestJson check.request then [] else
      ph.candidates.filterMap fun (retain, candidate) =>
        if (SyntaxMatch.programEq candidate run.state.layout.installed).isSome then some (name, retain) else none
  let [(name, retain)] := winners | throw (IO.userError s!"ambiguous or absent matching inspected plan: {winners}")
  -- Actually execute both links before renames in the same admitted reference
  -- world. Compare the observations to the subsequent CLI reference/certificate.
  let base := o.world
  let display := run.state.startupDisplay
  let before ← IO.ofExcept s.originalLink
  let after ← IO.ofExcept run.state.layout.link
  let src ← ReferenceRun.bounded before.link 20000 s.promises base display
  let dst ← ReferenceRun.bounded after 20000 s.promises base display
  let ⟨_⟩ ← IO.ofExcept src.certificate
  let ⟨_⟩ ← IO.ofExcept dst.certificate
  return Json.mkObj [("phases", toJson phases), ("winner", toJson name), ("retain", toJson retain),
    ("startupExact", toJson (run.state.startupUnits == s.startupUnits)),
    ("checks", toJson (checks.map Receipt.Check.toJson)), ("source", src.toJson (fun _ => none)),
    ("candidate", dst.toJson (fun _ => none))]

/-- Replay the successful prefix of a real operation log. Its final batch
uses the same attempt inspection and no-winner trace as authored proposals. -/
private def logRefusal (entry log : System.FilePath) (o : ReferenceOptions) : IO Json := do
  let ps := o.host.given
  let some name := entry.fileName | throw (IO.userError "expected filename")
  let parsed ← EsmSplit.ModuleFiles.loadModule entry
  let file ← IO.ofExcept (GraphModule.fromAST name parsed.program parsed.writtenImports parsed.constructorOffsets)
  let deps ← IO.ofExcept file.dependencies
  let root := entry.parent.getD "."
  let ops ← IO.ofExcept (Operation.parseLog (← IO.ofExcept (Json.parse (← IO.FS.readFile log))))
  let files ← discover file deps root false [name] (HostPromise.importMetaAbsentKeys ps)
  let mut state ← IO.ofExcept (GraphState.init ps name files)
  let existing ← ((ops.flatMap (·.moveOps)).map (·.target)).filterM fun (target : String) => (root / target).pathExists
  for op in ops.dropLast do state ← IO.ofExcept ((state.apply op existing).mapError (·.reason))
  let some op := ops.getLast? | throw (IO.userError "empty log")
  let p ← phase state existing op
  match state.apply op existing with
  | .error e => return refused [p.json "ordinary"] e
  | .ok _ => throw (IO.userError "expected a refused final batch")

public def main (args : List String) : IO Unit := do
  if let "--refused-log" :: entry :: log :: flags := args then
    IO.println (← logRefusal entry log (← IO.ofExcept (options {} flags))).compress
    return
  let entry :: spec :: mode :: flags := args | throw (IO.userError "expected entry, spec, rename flag, host flags")
  unless ["--renames=off", "--renames=on"].contains mode do throw (IO.userError "unknown rename mode")
  let o ← IO.ofExcept (options {} flags)
  let input ← LibraryBatch.load entry spec (mode == "--renames=on") o.host.given
  IO.println (← trace input entry spec o).compress

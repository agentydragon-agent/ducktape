module

import EsmSplit.CoreJS.SyntaxMatch
import Operations.AttemptComparison
import Operations.FreshGlobal
import Operations.GraphTrace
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

private def rowJson {s : GraphState} (a : BatchAttempt s) (v : AttemptComparison.Row) : Json :=
  let src := sourceRows a.pair
  let dst := targetRows a.pair
  let agree := match v.legacy, v.scalar with
    | .ok x, .ok y => x == y
    | .error _, .error _ => true
    | _, _ => false
  Json.mkObj [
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
private def phase (input : LibraryBatch.Input) (steps : List Resolved.Step) : IO Phase := do
  let s := input.initial
  let request := Resolved.Step.batch steps
  let .batch moves imports order := request | throw (IO.userError "expected an atomic batch")
  match seen : s.inspectBatch input.existing moves imports order false with
  | .error why => throw (IO.userError s!"plain preparation: {why.reason}")
  | .ok a =>
    let v := AttemptComparison.ofInspection seen
    let plain : Phase := ⟨[rowJson a v], "plain all-outcomes", [(false, a.candidate)], request⟩
    if v.legacy.toOption == some .allOutcomes then return plain
    if order == .preserve then return {plain with retry := "preserve order"}
    match kept : s.inspectBatch input.existing moves imports order true with
    | .error why => throw (IO.userError s!"retained preparation: {why.reason}")
    | .ok b =>
      if a.program.evalOrder == b.program.evalOrder then return {plain with retry := "same module order"}
      let w := AttemptComparison.ofInspection kept
      return ⟨plain.attempts ++ [rowJson b w], "reached", plain.candidates ++ [(true, b.candidate)], request⟩

private def Phase.json (p : Phase) (name : String) :=
  Json.mkObj [("proposal", toJson name), ("retention", toJson p.retry), ("attempts", toJson p.attempts)]

private def trace (input : LibraryBatch.Input) (entry spec : System.FilePath) (o : ReferenceOptions) : IO Json := do
  let s := input.initial
  let p ← phase input input.steps
  let ordinary := SelectorReadback.execute s input.existing false input.steps
  let exact := ordinary.toOption.any fun r => r.1.state.startupUnits == s.startupUnits
  let mut phases := [p.json "ordinary"]
  let mut candidates := [("ordinary", p)]
  let result ← if exact then pure ordinary else do
    let chunk ← chunkFor input entry spec
    if let some (proposal, _) := Resolved.sourceOrder? s input.existing [chunk] input.steps then
      let q ← phase input [proposal]
      phases := phases ++ [q.json "source-order"]
      candidates := candidates ++ [("source-order", q)]
    pure (SelectorReadback.executePreferred s input.existing false [chunk] input.steps)
  let (run, _) ← IO.ofExcept (result.mapError (·.refusal.reason))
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

public def main (args : List String) : IO Unit := do
  let entry :: spec :: mode :: flags := args | throw (IO.userError "expected entry, spec, rename flag, host flags")
  unless ["--renames=off", "--renames=on"].contains mode do throw (IO.userError "unknown rename mode")
  let o ← IO.ofExcept (options {} flags)
  let input ← LibraryBatch.load entry spec (mode == "--renames=on") o.host.given
  IO.println (← trace input entry spec o).compress

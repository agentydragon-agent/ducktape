module

import EsmSplit.CoreJS.SyntaxMatch
import Operations.AttemptComparison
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

private def trace (input : LibraryBatch.Input) (chunk : Resolved.ChunkPlacement) : IO Json := do
  let s := input.initial
  let .error _ := SelectorReadback.execute s input.existing false input.steps |
    throw (IO.userError "ordinary selector accepted; recheck retry reachability")
  let some (proposal, parts?) := Resolved.sourceOrder? s input.existing [chunk] input.steps |
    throw (IO.userError "no source-order proposal after ordinary refusal")
  let op := Resolved.Step.batch [proposal]
  let .batch moves imports order := op | throw (IO.userError "expected atomic proposal")
  match seen : s.inspectBatch input.existing moves imports order false with
  | .error why => throw (IO.userError s!"source-order preparation: {why.reason}")
  | .ok a =>
    let row := AttemptComparison.ofInspection seen
    let src := sourceRows a.pair
    let dst := targetRows a.pair
    let selected ← IO.ofExcept ((SelectorReadback.executePreferred s input.existing false [chunk] input.steps).mapError (·.refusal.reason))
    let checks := Receipt.checks (Receipt.index input.steps) false selected.1.steps.toList
    unless checks.map (Receipt.requestJson ·.request) == [Receipt.requestJson op] do
      throw (IO.userError "preferred selector chose a different request")
    unless (SyntaxMatch.programEq a.candidate selected.1.state.layout.installed).isSome do
      throw (IO.userError "preferred selector installed a different program")
    let ordinary := Resolved.Step.batch input.steps
    unless Receipt.requestJson ordinary != Receipt.requestJson op &&
        (ordinary.moveOps.map fun m => (m.source, m.target, m.units)) ==
          (moves.map fun m => (m.source, m.target, m.units)) do
      throw (IO.userError "expected different requests for identical unit placements")
    return Json.mkObj [
      ("checks", toJson (checks.map Receipt.Check.toJson)), ("inferred", toJson parts?.isSome),
      ("rows", toJson src.length), ("sameOrder", toJson (ids src == ids dst)),
      ("sameStartupOrder", toJson (s.startupUnits == selected.1.state.startupUnits)),
      ("legacy", toJson (match row.legacy with | .ok x => x.label | .error e => e.reason)),
      ("scalar", toJson (match row.scalar with | .ok x => x.label | .error e => e))]

public def main (args : List String) : IO Unit := do
  let entry :: spec :: ids := args | throw (IO.userError "expected bundle, spec directory and host promise IDs")
  let host ← IO.ofExcept (ids.foldlM (fun (ps : HostPromises) id => do ps.add (← HostPromise.ofId id)) {})
  let input ← LibraryBatch.load entry spec false host.given
  IO.println (← trace input (← chunkFor input entry spec)).compress

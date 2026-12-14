module

import Operations.InputSlices
import Operations.SelectorResolution
import Operations.SelectorSpecTree
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import Hash.Sha256.Fast
import Hash.Sha256.Hex

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CallablePromotion
open Lean (Json)

/-- Resolve the authored single group on the original, unmodified entry.
No startup result or placement preview supplies rows or instructions. -/
private def prepare (spec : AuthoredSpec.Tree) (entry text : String) :
    Except String (CallableReceiver.Plan × Json) := do
  let sources := [(entry, text)]
  let input ← CallableReceiver.parse sources
  let some (file, _, _) := input.files[0]? | throw "missing entry"
  let chunk := spec.config.mainChunkId
  unless spec.modules.all (·.chunk == chunk) do throw "expected one chunk"
  let modules := spec.modules.map fun m =>
    ({ path := m.path, canonicalPath := some m.canonicalPath, spec := m.contents } : SelectorCandidates.ModuleSpec)
  let some (_, importOrder) := spec.config.importOrder.find? (·.1 == chunk) | throw "missing import order"
  let (placement, hits) ← (SelectorOutput.resolveChunkWithDiagnostics {
    chunk, modules, importOrder, program := file.ast
    sourceSha256 := some (Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 text.toUTF8))
    chunkImports := (spec.config.chunkImports.find? (·.1 == chunk)).map (·.2) }).mapError (·.reason)
  let selected ← SelectorResolution.certify input modules ⟨chunk, entry, placement⟩ hits
  let steps ← Resolved.steps input [selected.chunk] [⟨chunk, entry⟩] []
  let moves := steps.flatMap (·.moves)
  unless moves.length == 1 && SelectorResolution.retained [selected] moves do throw "expected one retained move"
  let ops := SelectorReadback.operations false steps
  let plan ← CallableReceiver.prepare sources entry ops
  discard <| SelectorReadback.check [selected.chunk] moves ops plan.final
  return (plan, Lean.toJson (moves.map (·.toJson)))

public def main (args : List String) : IO Unit := do
  let [input, root, dest] := args | throw (IO.userError "expected input, spec and staging destination")
  let some entry := (System.FilePath.mk input).fileName | throw (IO.userError "missing entry name")
  let dir := System.FilePath.mk root
  let spec ← AuthoredSpec.loadTree (dir / "config.yaml") (dir / "modules")
  let (plan, moves) ← IO.ofExcept (prepare spec entry (← IO.FS.readFile input))
  let some view := InputSlices.derive? plan | throw (IO.userError "missing input view")
  let rows := view.entries
  let parts ← plan.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      plan.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let verdict ← certifyOutput parts dest "whole-view" fun tree => do
    let texts := parserInputs plan tree
    let total := (texts.map String.utf8ByteSize).sum
    let start ← IO.monoMsNow
    let result := InputSlices.checkRequired plan tree rows
    let .ok ⟨checked⟩ := result | return result.map fun _ => Json.null
    have _ := InputSlices.coverage checked
    let elapsed := (← IO.monoMsNow) - start
    -- Change only the evidence supplied to the gate. Both controls use
    -- the original plan and the very same physical readback.
    let (key, text) :: rest := rows | return .error "missing callable rows"
    let .error "callable source view is missing or different" := InputSlices.checkRequired plan tree rest
      | return .error "expected incomplete evidence refusal"
    let corrupt := (key, text ++ " ") :: rest
    let .error "callable source differs from the supplied text" := InputSlices.checkRequired plan tree corrupt
      | return .error "expected corrupted evidence refusal"
    return .ok (Json.mkObj [
      ("moves", moves), ("sites", Lean.toJson rows.length), ("bytes", Lean.toJson (bytes rows)),
      ("parserInputs", Lean.toJson texts.length), ("parserBytes", Lean.toJson total),
      ("units", Lean.toJson (units plan)), ("work", Lean.toJson (total * rows.length)),
      ("checkMs", Lean.toJson elapsed)])
  IO.println (← IO.ofExcept verdict).compress

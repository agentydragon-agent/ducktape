module

import Operations.SelectorReadback
import Operations.SelectorOutput
import Hash.Sha256.Fast
import Hash.Sha256.Hex
import NativeJs.Input

namespace EsmSplit.Approaches.Operations

open Resolved SelectorReadback

private def entry := "entry.mjs"

private def member (path binding readable : String) : SelectorCandidates.ModuleSpec :=
  { path, spec := { members := #[{ name := some readable, binding := { name := binding } }] } }

private def resolve (source : String) (modules : Array SelectorCandidates.ModuleSpec) :
    Except String (GraphInput × ChunkPlacement) := do
  let parsed ← NativeJs.resolveSource source
  let program := parsed.program
  let input ← ({} : GraphInput).push (← GraphModule.fromAST entry program)
  let digest := Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 source.toUTF8)
  let placement ← SelectorOutput.resolveChunk
    { chunk := "main", program, modules, importOrder := modules.map (·.path), sourceSha256 := some digest }
  return (input, ⟨"main", entry, placement⟩)

private def controls : IO Unit := do
  let (input, chunk) ← IO.ofExcept (resolve "const a = 7; const b = 7; export const result = a + b;"
    #[member "left" "a" "a", member "right" "b" "b"])
  let steps ← IO.ofExcept (Resolved.steps input [chunk] [] [])
  let initial ← IO.ofExcept (GraphState.init [] entry input)
  let (batch, _) ← IO.ofExcept ((execute initial [] false steps).mapError (·.refusal.reason))
  let ops := operations false steps
  let _ ← IO.ofExcept (check [chunk] batch.moves ops batch.state)
  unless batch.moves.map (·.operation.units) == [[0], [1]] do
    throw (IO.userError "expected two singleton owners")
  -- Alter only the original owner rows. The accepted moves and the graph
  -- (including both equal-valued declarations) still agree with each other.
  let ownership := chunk.placement.ownership
  let stale := { ownership with units := #[⟨0, some "right"⟩, ⟨1, some "left"⟩, ⟨2, none⟩] }
  let swapped := { chunk with placement := { chunk.placement with ownership := stale } }
  if (check [swapped] batch.moves ops batch.state).isOk then
    throw (IO.userError "swapped resolver ordinals passed with an unchanged graph")
  if (check [chunk] batch.moves (operations false steps.reverse) batch.state).isOk then
    throw (IO.userError "batch assembly reordered the accepted owners")
  -- Only the first owner requests a nonexistent provider. Retry must
  -- rebuild the chunk's import list without that owner.
  let retry := { chunk with placement := { chunk.placement with imports := [("left", [.module "missing"])] } }
  let attempts ← IO.ofExcept (Resolved.steps input [retry] [] [])
  if (execute initial [] false attempts).isOk then
    throw (IO.userError "missing provider should refuse the batch")
  let attempt (step : Step) (known : Option Refusal) :
      StateT (Selection initial [] true) (Except String) (Option Refusal) := do
    if known.isSome then return known
    match (← get).push step with
    | .error why => return some why
    | .ok next => set next; return none
  let ((), kept) ← IO.ofExcept ((convert input [retry] [] [] attempt).run (empty initial []))
  unless kept.moves.map (·.owner) == ["right"] do
    throw (IO.userError "retry retained the wrong owners")
  let retained := operations true kept.steps.toList
  let _ ← IO.ofExcept (check [retry] kept.moves retained kept.state)
  if (check [retry] batch.moves ops kept.state).isOk then
    throw (IO.userError "refused batch took credit for the retry")

end EsmSplit.Approaches.Operations

public def main : IO Unit := EsmSplit.Approaches.Operations.controls

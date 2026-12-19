module

import Operations.OfferTree
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection
open OfferTree

/-- A concrete conservative motion validator for the independent-demand control.
It supplies full strength only for an actual OrderedPlacement on this pair. -/
private def ordered (s : GraphState) : Validate s := fun _ pair => do
  let some ⟨ready⟩ := StateMatch.probe pair.before.ready pair.after.ready
    | throw (Refusal.ofReason "hoisted link states differ")
  let placement ← (checkOrderedPlacement pair (OrderedMachine.scheduleRows pair) ready false).mapError
    (fun e => Refusal.ofReason e.reason)
  have _links := placement.links
  return .allOutcomes

private def entry := "entry.mjs"

private def initial (source : String) : IO GraphState := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [.ecmascript] entry input)

/-- Moving the last direct use of table changes which module enters it first.
The two literal bindings commute for the ordinary checker, but reordered rows
do not form an ordered-placement certificate. -/
private def lastUse (tableRhs keyRhs : String) : IO (GraphState × List MoveOperation) := do
  let start ← initial s!"const table = {tableRhs}; const key = {keyRhs}; const alias = table; export const pair = [key, alias];"
  let table ← IO.ofExcept ((start.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  return (s, [⟨entry, "alias.mjs", [2], .exact ["table.mjs"]⟩])

public def main : IO Unit := do
  let (s, moves) ← lastUse "7" "11"
  let tree := build s [] moves [] .checked (ordered s)
  let .checked _ .full := original tree | throw (IO.userError "ordinary did not stop on plain")
  let alt := alternative tree
  let .ok (true, .allOutcomes) := alt.result | throw (IO.userError "ordered placement did not recover by retention")
  unless alt.path == .offered do throw (IO.userError "missing alternative-only retry")
  let .ready p kept := tree | throw (IO.userError "missing plain plan")
  let .error why := p.alternative.get | throw (IO.userError "plain rows unexpectedly ordered")
  unless why.reason.contains "source order" do throw (IO.userError why.reason)
  let .offered _ := kept.get | throw (IO.userError "missing retained plan")
  let (weak, moves) ← lastUse "new WeakMap([])" "{id:7}"
  let both := build weak [] moves [] .checked (ordered weak)
  let .checked _ (.checked _) := original both | throw (IO.userError "expected shared retry")
  let .ok (true, .allOutcomes) := (alternative both).result | throw (IO.userError "shared retry lost")

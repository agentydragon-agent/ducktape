module

import Operations.OfferGraph
import Operations.OfferTreeFixture
import Operations.LibraryBatch

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection

-- Mark the complete selector, including planning, links and checked graph
-- construction. Inspect the winning graph outside these native boundaries.
@[noinline] private def wholeOriginal (s : GraphState) (b : OfferTree.Batch) :=
  s.apply (.batch b.moves b.rows b.order) b.existing

@[noinline] private def wholeAlternative (s : GraphState) (b : OfferTree.Batch) :
    Except Refusal GraphState :=
  (OfferGraph.run s b).result.map (·.step.next)

private def run (s : GraphState) (b : OfferTree.Batch) (method : String) : IO GraphState := do
  let result ← match method with
    | "original" => pure (wholeOriginal s b)
    | "alternative" => pure (wholeAlternative s b)
    | _ => throw (IO.userError "expected original or alternative")
  let next ← IO.ofExcept (result.mapError (·.reason))
  unless next.layout.strength == .allOutcomes && next.promises == s.promises &&
      next.layout.moves == s.layout.moves ++ b.moves do
    throw (IO.userError "unexpected winning graph")
  return next

private def exerciseSelection (shape method : String) : IO Unit := do
  let (table, key, retained) ← match shape with
    | "plain" => pure ("7", "11", false)
    | "different" => pure ("Object.defineProperty", "true", method == "alternative")
    | "retained" => pure ("new WeakMap([])", "{id:7}", true)
    | _ => throw (IO.userError "expected plain, different or retained")
  let (s,b) ← OfferTree.Fixture.lastUse table key
  let next ← run s b method
  let link ← IO.ofExcept next.layout.link
  let ids := (unitsOf link.linked).map (·.id)
  let expected := (if retained then ["table.mjs"] else []) ++ ["key.mjs","alias.mjs"]
  let names := (next.checked.program.find "entry.mjs").map fun m => m.imports.map (·.source)
  unless ids == (if retained then [0,1,2,3] else [1,0,2,3]) && names == some expected do
    throw (IO.userError s!"unexpected {shape}/{method} winner: {ids}, {names}")

public def main (args : List String) : IO Unit := do
  if args.isEmpty then
    for shape in ["plain","different","retained"] do
      for method in ["original","alternative"] do exerciseSelection shape method
    return
  if let ["acorn",method,entry,spec] := args then
    let input ← LibraryBatch.load entry spec true [.ecmascript]
    let .batch moves rows order := Resolved.Step.batch input.steps | throw (IO.userError "not a batch")
    let next ← run input.initial ⟨input.existing, moves, rows, order⟩ method
    let link ← IO.ofExcept next.layout.link
    let ids := (unitsOf link.linked).map (·.id)
    unless ids.length == 446 && next.startupUnits == input.initial.startupUnits do
      throw (IO.userError "unexpected Acorn selection")
    return
  let [shape,method] := args | throw (IO.userError "expected shape and method")
  exerciseSelection shape method

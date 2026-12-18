module

import Operations.AlignedScalarFixture
import Operations.ScalarRowIndex
import Operations.ScalarSchedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows AlignedScalarFixture

/-- Group the even and odd original occurrences into the two requested owners.
In the neighbor, row 1 reads row 2. Grouping the even rows moves cell2's lexical
initialization across that read. The two links still resolve the same cells. -/
private def programs (n : Nat) (hazard : Bool) : Except String (Program × Program) := do
  let ids := List.range n
  let evens := ids.filter (fun i => i % 2 == 0)
  let odds := ids.filter (fun i => i % 2 == 1)
  let decl := fun i => s!"const cell{i} = " ++ (if hazard && i == 1 then "cell2" else "1") ++ ";"
  let text := fun (xs : List Nat) => String.join (xs.map decl)
  let p ← decode [("main.mjs", ids, text ids)]
  let q ← decode [
    ("main.mjs", [], "import './even.mjs'; import './odd.mjs';"),
    ("even.mjs", evens, String.join (evens.map fun i => (if hazard && i == 2 then "export " else "") ++ decl i)),
    ("odd.mjs", odds, (if hazard then "import {cell2} from './even.mjs';" else "") ++ text odds)]
  return (p, q)

-- Keep these boundaries visible to Callgrind; each invocation delegates to
-- the existing row, rank or effect checker on actual linked schedules.
@[noinline] private def sourceRow (rs : List LinkedUnit) (id : Nat) := rowAt rs id
@[noinline] private def targetRank (pair : CheckedProbePair p q) (id : Nat) := ScalarSchedule.rank pair id
@[noinline] private def footprint (rs : List LinkedUnit) (id : Nat) := ScalarSchedule.effect (sourceRow rs id)

private def sample (mode : String) (n : Nat) (hazard : Bool) : IO Unit := do
  let (p,q) ← IO.ofExcept (programs n hazard)
  let pair ← IO.ofExcept (checkProbePair p q)
  let rs := sourceRows pair
  let ts := targetRows pair
  let ids := List.range n
  unless source pair == ids && target pair == ids.filter (fun i => i % 2 == 0) ++ ids.filter (fun i => i % 2 == 1) do
    throw (IO.userError "unexpected linked order")
  if mode == "reference" then
    unless (side? rs (sourceRow rs)).isSome && (side? ts (sourceRow rs)).isSome do
      throw (IO.userError "reference alignment")
  else if mode == "indexed" then
    let _ ← IO.ofExcept (indexedSides rs ts)
  else if mode == "schedule" then
    let hit := ScheduleFrontier.validate (footprint rs) (targetRank pair) (source pair) (target pair)
    if hit == hazard then throw (IO.userError "unexpected schedule verdict")
  else
    let verdict := ScalarSchedule.check pair
    match hazard, verdict with
    | false, .ok _ | true, .error "conflicting schedule" => pure ()
    | _, .error e => throw (IO.userError e)
    | _, .ok _ => throw (IO.userError "crossed barrier accepted")
    let _ ← IO.ofExcept (indexedSides rs ts)

public def main (args : List String) : IO Unit := do
  if let [mode, size] := args then
    let some n := size.toNat? | throw (IO.userError "invalid row count")
    sample mode n false
  else
    for n in [8, 16, 32] do
      sample "both" n false
      sample "both" n true
    -- A slot with the right ordinal but the wrong live binding still fails.
    let p ← IO.ofExcept sourceProgram
    let q ← IO.ofExcept (targetProgram true)
    let pair ← IO.ofExcept (checkProbePair p q)
    let .error "candidate row mismatch" := indexedSides (sourceRows pair) (targetRows pair) |
      throw (IO.userError "accepted redirected capture")

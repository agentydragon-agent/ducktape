module

import Operations.AlignedScalarFixture
import Operations.ScalarSchedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows AlignedScalarFixture

private def indexOnly (u : LinkedUnit) : ScheduleFrontier.Effect :=
  (ScalarFrames.Write.check? u).map fun x => ⟨[], [x.cell.index]⟩

/-- A lone changed ID also changes the maximum allocated region. Keeping one later
ID fixed isolates the coverage refusal: both executions start from the same state. -/
private def changedOccurrence (anchored : Bool) : IO Unit := do
  let ids := fun id => if anchored then [id, 42] else [id]
  let text := if anchored then "0; 1;" else "0;"
  let program := fun id => decode [("main.mjs", ids id, text)]
  let p ← IO.ofExcept (program 1)
  let q ← IO.ofExcept (program 41)
  let self ← IO.ofExcept (checkProbePair p p)
  let _ ← IO.ofExcept (ScalarSchedule.check self)
  let pair ← IO.ofExcept (checkProbePair p q)
  unless source pair == ids 1 && target pair == ids 41 do
    throw (IO.userError "expected only the first occurrence ID to change")
  unless (StateMatch.probe pair.before.ready pair.after.ready).isSome == anchored do
    throw (IO.userError "unexpected ready state after changing one occurrence ID")
  for side in [p, q] do
    let .ok () _ := Machine.runProgram World.probe [] 128 side
      | throw (IO.userError "unchanged expressions failed")
  let .error why := ScalarSchedule.check pair | throw (IO.userError "accepted the changed occurrence")
  if !anchored && why == "different initialized links" then return
  unless why.contains "occurrence" || why.contains "coverage" do
    throw (IO.userError s!"expected an occurrence coverage refusal, got: {why}")

public def main : IO Unit := do
  changedOccurrence false
  changedOccurrence true
  let p ← IO.ofExcept sourceProgram
  let q ← IO.ofExcept (targetProgram false)
  let pair ← IO.ofExcept (checkProbePair p q)
  unless source pair == [0,1,2,3] && target pair == [0,2,1,3] do
    throw (IO.userError "unexpected occurrence orders")
  let some b := ScalarFrames.Write.check? (row pair 1) | throw (IO.userError "missing b write")
  let some c := ScalarFrames.Write.check? (row pair 2) | throw (IO.userError "missing c write")
  unless b.cell.index == c.cell.index && b.cell.region != c.cell.region do
    throw (IO.userError "expected a shared index in different regions")
  if ScheduleFrontier.validate (fun i => indexOnly (row pair i)) (ScalarSchedule.rank pair)
      (source pair) (target pair) then
    throw (IO.userError "index-only footprints missed the false conflict")
  let ⟨h⟩ ← IO.ofExcept (ScalarSchedule.check pair)
  let _ := (h.exactLayout []).allOutcomes
  let _ := h.checkpoint World.probe [] 128

  let bad ← IO.ofExcept (targetProgram true)
  let other ← IO.ofExcept (checkProbePair p bad)
  let .error "candidate row mismatch" := ScalarSchedule.check other |
    throw (IO.userError "accepted a redirected live binding")

  -- Both links align, but the read of a would run before its initialization.
  let src ← IO.ofExcept (decode [("main.mjs", [0,1], "const a = 2; export const b = a;")])
  let dst ← IO.ofExcept (decode [("main.mjs", [1,0], "export const b = a; const a = 2;")])
  let early ← IO.ofExcept (checkProbePair src dst)
  let .error "conflicting schedule" := ScalarSchedule.check early |
    throw (IO.userError "expected the read to block the crossing")

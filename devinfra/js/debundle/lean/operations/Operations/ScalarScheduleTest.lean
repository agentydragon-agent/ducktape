module

import Operations.AlignedScalarFixture
import Operations.ScalarSchedule
import Operations.ScheduleIndex

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows AlignedScalarFixture

private def indexOnly (u : LinkedUnit) : ScheduleFrontier.Effect :=
  (ScalarFrames.Write.check? u).map fun x => ⟨[], [x.cell.index]⟩

/-- The index validates dense source slots, but the linked row table is keyed by occurrence ID.
Here slot 1 denotes occurrence 41. Looking up IDs 0 and 1 directly would see two literal
writes and authorize moving a read before initialization. -/
private def indexedRead : IO Unit := do
  for (rhs, safe) in [("2", true), ("a", false)] do
    let init := "const a = 2;"
    let read := "export const b = " ++ rhs ++ ";"
    let tail := "const c = 3;"
    let p ← IO.ofExcept (decode [("main.mjs", [1,41,0], init ++ read ++ tail)])
    let q ← IO.ofExcept (decode [("main.mjs", [41,1,0], read ++ init ++ tail)])
    let pair ← IO.ofExcept (checkProbePair p q)
    let _ ← IO.ofExcept (AlignedScalarRows.check pair)
    let x : ScheduleFrontier.ScheduleIndex :=
      ⟨(source pair).toArray, (target pair).toArray, #[1,0,2], #[1,0,2]⟩
    let byId := fun id => ScalarSchedule.effect (row pair id)
    unless x.check && x.validate (fun i => byId (ScheduleFrontier.ScheduleIndex.slot x.sourceKeys i)) == safe &&
        ScalarSchedule.valid pair == safe do
      throw (IO.userError "indexed or reference validator lost the linked read")
    unless x.validate byId do
      throw (IO.userError "the wrong slot-to-ID lookup no longer hides the crossing")
    let .ok () _ := Machine.runProgram World.probe [] 128 p | throw (IO.userError "source failed")
    if safe then
      let .ok () _ := Machine.runProgram World.probe [] 128 q | throw (IO.userError "literal swap failed")
    else
      let .throw (.error .reference _) _ := Machine.runProgram World.probe [] 128 q
        | throw (IO.userError "expected an early lexical read")

public def main : IO Unit := do
  indexedRead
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

module

import Operations.AlignedScalarFixture
import Operations.ScalarSchedule
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows AlignedScalarFixture

private def indexOnly (u : LinkedUnit) : ScheduleFrontier.Effect :=
  (ScalarFrames.Write.check? u).map fun x => ⟨[], [x.cell.index]⟩

/-- Extract a and c ahead of b. The unchanged entry imports b and enqueues
two resumptions. Neither call may be crossed by the literal-write exchanges. -/
private def fifoAfterSplit : IO Unit := do
  let entry := ("main.mjs", [3,4,5,6], "import { b } from './prefix.mjs'; export let digits = 0; " ++
    "async function append(x) { const v = await Promise.resolve(x); digits = digits * 10 + v; } " ++
    "append(1); append(b);")
  let p ← IO.ofExcept (decode [entry, ("prefix.mjs", [0,1,2], "const a = 1; export const b = 2; const c = 3;")])
  let q ← IO.ofExcept (decode [entry, ("prefix.mjs", [1], "import './pair.mjs'; export const b = 2;"),
    ("pair.mjs", [0,2], "const a = 1; const c = 3;")])
  let pair ← IO.ofExcept (checkProbePair p q)
  unless source pair == [0,1,2,3,4,5,6] && target pair == [0,2,1,3,4,5,6] do
    throw (IO.userError "expected the split to move c before b")
  unless (ScalarSchedule.effect (row pair 5)).isNone && (ScalarSchedule.effect (row pair 6)).isNone do
    throw (IO.userError "expected enqueue calls to be barriers")
  let ⟨h⟩ ← IO.ofExcept (ScalarSchedule.check pair)
  let src ← IO.ofExcept (ScalarStartup.source p [])
  have _transferred := h.startup src
  -- Observe the actual candidate checkpoint and drain through its live entry binding.
  let l := pair.after.forWorld ScalarStartup.world []
  let cells ← IO.ofExcept (EntryExports.resolve q.entry l.linked)
  let some cell := cells.lookup "digits" | throw (IO.userError "missing public digits")
  let .ok () checkpoint := beforeJobs ScalarStartup.world [] 128 q | throw (IO.userError "no checkpoint")
  unless checkpoint.jobs.size == 2 do throw (IO.userError "expected two pending jobs")
  let .ok (.num 0) _ := readCell cell checkpoint | throw (IO.userError "digits changed before drain")
  let .fuel := Machine.drainJobs 128 1 checkpoint | throw (IO.userError "one job budget completed both jobs")
  let .ok () final := Machine.runProgram ScalarStartup.world [] 128 q | throw (IO.userError "startup stopped")
  unless final.jobs.isEmpty do throw (IO.userError "incomplete drain")
  let .ok (.num 12) _ := readCell cell final | throw (IO.userError "wrong FIFO result")

public def main : IO Unit := do
  fifoAfterSplit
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

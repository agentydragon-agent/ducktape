module

import Operations.AlignedScalarFixture
import Operations.ScalarSchedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows AlignedScalarFixture

private def indexOnly (u : LinkedUnit) : ScheduleFrontier.Effect :=
  (ScalarFrames.Write.check? u).map fun x => ⟨[], [x.cell.index]⟩

public def main : IO Unit := do
  let p ← IO.ofExcept sourceProgram
  let q ← IO.ofExcept (targetProgram false)
  let pair ← IO.ofExcept (checkProbePair p q)
  unless source pair == [0,1,2,3] && target pair == [0,2,1,3] do
    throw (IO.userError "unexpected occurrence orders")
  let some b := ScalarFrames.Write.check? (row pair 1) | throw (IO.userError "missing b write")
  let some c := ScalarFrames.Write.check? (row pair 2) | throw (IO.userError "missing c write")
  unless b.cell.index == c.cell.index && b.cell.region != c.cell.region do
    throw (IO.userError "expected a shared index in different regions")
  let x := ScalarSchedule.slots pair
  if x.validate (indexOnly ∘ ScalarSchedule.unitAt pair) then
    throw (IO.userError "index-only footprints missed the false conflict")
  let ⟨h⟩ ← IO.ofExcept (ScalarSchedule.check pair)
  let _ := (h.exactLayout []).allOutcomes
  let _ := h.checkpoint World.probe [] 128

  -- The occurrence IDs must not be mistaken for the positions of the rows.
  let left ← IO.ofExcept (decode [("main.mjs", [91,7,43], "const a=2; const b=3; export const result=a+b;")])
  let right ← IO.ofExcept (decode [("main.mjs", [7,91,43], "const b=3; const a=2; export const result=a+b;")])
  let sparse ← IO.ofExcept (checkProbePair left right)
  let sx := ScalarSchedule.slots sparse
  unless sx.forward == #[1,0,2] && sx.inverse == #[1,0,2] &&
      (ScalarSchedule.unitAt sparse 0).id == 91 && sx.rank 0 == 2 do
    throw (IO.userError "sparse occurrence mapped to the wrong position")
  let ⟨sh⟩ ← IO.ofExcept (ScalarSchedule.check sparse)
  let _ := (sh.exactLayout []).allOutcomes
  let _ := sh.checkpoint World.probe [] 128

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

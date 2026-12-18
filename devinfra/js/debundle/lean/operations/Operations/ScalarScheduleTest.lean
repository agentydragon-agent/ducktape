module

import Operations.AlignedScalarFixture
import Operations.ScalarSchedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows AlignedScalarFixture

private def indexOnly (u : LinkedUnit) : ScheduleFrontier.Effect :=
  (ScalarFrames.Write.check? u).map fun x => ⟨[], [x.cell.index]⟩

/-- The entry never reads the dependency's public alias. The motion proof may therefore
hold at every bound even though an original module exposes the wrong live cell. -/
private def dependencyExport : IO Unit := do
  let dep := "dep.mjs"
  let program := fun provider => decode [
    ("main.mjs", [2], "import './dep.mjs'; export const marker = 1;"),
    (dep, [0,1], "const left=7; const right=9; export {" ++ provider ++ " as value};")]
  let p ← IO.ofExcept (program "left")
  let q ← IO.ofExcept (program "right")
  let pair ← IO.ofExcept (checkProbePair p q)
  let ⟨h⟩ ← IO.ofExcept (ScalarSchedule.check pair)
  have _evaluator := (h.exactLayout []).allOutcomes
  have _machine := h.checkpoint World.probe [] 128
  let observe {p : Program} (link : CheckedLink p World.probe []) : IO (Addr × Val) := do
    let api ← IO.ofExcept (EntryExports.resolve dep link.linked)
    let some cell := api.lookup "value" | throw (IO.userError "dependency lost its export")
    let .ok () s := Machine.runProgram World.probe [] 128 p | throw (IO.userError "startup failed")
    let .ok v _ := readCell cell s | throw (IO.userError "uninitialized dependency export")
    return (cell, v)
  let (before, v) ← observe pair.before
  let (after, w) ← observe pair.after
  unless before != after && v == .num 7 && w == .num 9 do
    throw (IO.userError "expected the dependency alias to resolve to a different initialized cell")

public def main : IO Unit := do
  dependencyExport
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

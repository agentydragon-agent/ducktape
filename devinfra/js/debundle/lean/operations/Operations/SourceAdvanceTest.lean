module

import Operations.SourceAdvance
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

-- A normally imported coverage proof can use the frame addresses directly.
example (before : Nat → ArithmeticAdvance.Probe) (row : Nat → LinkedUnit) (i : Nat) :
    (ArithmeticAdvance.traceOf before row).reads i = ArithmeticFrame.reads (row i) ∧
    (ArithmeticAdvance.traceOf before row).writes i = ArithmeticFrame.writes (row i) := ⟨rfl, rfl⟩

example (before : Nat → ArithmeticAdvance.Probe) (row : Nat → LinkedUnit) (r f) :
    ArithmeticAdvance.Invariant (ArithmeticAdvance.traceOf before row) r f (fun _ => False) (before 0) :=
  ArithmeticAdvance.initial _ _ _

private def agreeOn (s t : State World.probe) (cs : List Addr) :=
  cs.all fun c => decide (s.cellAt c = t.cellAt c)

public def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "expected arithmetic entry")
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",List.range 7,← IO.FS.readFile path)])
  let pair ← IO.ofExcept (checkProbePair p p)
  let rows := AlignedScalarRows.sourceRows pair
  let row := AlignedScalarRows.row pair
  let mut ref := #[pair.before.ready]
  for u in rows do
    let some prior := ref.back? | throw (IO.userError "empty reference trace")
    let some b := ArithmeticPrefix.budget? prior [u] | throw (IO.userError "missing source certificate")
    ref := ref.push b.next
  let a := ArithmeticAdvance.traceOf (fun i => ref[i]?.getD pair.before.ready) row
  let effects := a.effects (fun _ => true)
  -- This fixture has no unknown rows. Compare against the existing checked
  -- footprints, then use the original index and its one frontier scan.
  for i in List.range 7 do
    match effects i, ArithmeticScan.footprint (row i) with
    | some x, some y => unless x.reads == y.reads && x.writes == y.writes do throw (IO.userError "wrong frame keys")
    | _, _ => throw (IO.userError "expected known arithmetic row")
  let writes := ArithmeticFrame.writes (row 5)
  let [balance,posted] := writes | throw (IO.userError "expected inner and lexical destinations")
  let atPosted := a.before 5
  unless (atPosted.cellAt balance) == some ⟨some (.num 10),true⟩ &&
      (atPosted.cellAt posted) == some ⟨none,false⟩ do throw (IO.userError "wrong pre-assignment binding records")
  let changedDest := atPosted.assign posted (.num 0)
  unless agreeOn changedDest atPosted (a.reads 5) && !agreeOn changedDest atPosted (a.touch 5) do
    throw (IO.userError "RHS-only agreement missed a changed destination")
  for (order, firstBad) in [([2,0,1,3,4,5,6],none), ([0,1,3,4,5,2,6],none),
      ([1,0,2,3,4,5,6],some 1), ([0,1,2,3,5,4,6],some 4)] do
    let ok := (ScheduleFrontier.ScheduleIndex.ofKeys (List.range 7) order).validate effects
    unless ok == firstBad.isNone do throw (IO.userError "unexpected scan result")
    let mut s := pair.before.ready
    let mut bad := none
    for i in order do
      if !agreeOn s (a.before i) (a.touch i) then
        bad := some i
        break
      let .ok () t := Machine.runUnits 12 [row i] s | throw (IO.userError "certified row failed")
      unless agreeOn t (a.before (i+1)) (a.writes i) do throw (IO.userError "wrong post-record")
      s := t
    unless bad == firstBad do throw (IO.userError "wrong first binding disagreement")
    if bad.isNone then
      unless (s.cellAt balance) == some ⟨some (.num 15),true⟩ && (s.cellAt posted) == some ⟨some (.num 15),false⟩ do
        throw (IO.userError "wrong post-assignment binding records")

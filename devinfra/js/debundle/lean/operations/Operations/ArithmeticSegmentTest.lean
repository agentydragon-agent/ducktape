module

import Operations.AlignedScalarFixture
import Operations.ArithmeticSegment

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows ArithmeticSegment

private def fixture (order : List Nat) : Except String Program := do
  let statements := ["export const area = 6 * 7;", "export let balance = 10;", "export const before = balance;"]
  AlignedScalarFixture.decode [("main.mjs", order, String.join (← order.mapM fun i =>
    match statements[i]? with | some stmt => pure stmt | none => throw "unknown occurrence"))]

public def main : IO Unit := do
  let p ← IO.ofExcept (fixture [0,1,2])
  let q ← IO.ofExcept (fixture [1,2,0])
  let pair ← IO.ofExcept (checkProbePair p q)
  unless source pair == [0,1,2] && target pair == [1,2,0] do throw (IO.userError "wrong orders")
  let ⟨a⟩ ← IO.ofExcept (AlignedScalarRows.check pair)
  let s := pair.before.ready
  let us := (source pair).map (row pair)
  let vs := (target pair).map (row pair)
  if (ArithmeticPlacement.check? s us vs).isSome then throw (IO.userError "old guard no longer applies")
  let some ⟨c⟩ := compare? s us vs | throw (IO.userError "missing snapshot comparison")
  let _ := (ArithmeticSegment.exactLayout a c []).allOutcomes
  let _ := ArithmeticSegment.checkpoint a c World.probe [] 7
  for rows in [us, vs] do
    let .fuel := runUnits 2 rows s | throw (IO.userError "evaluator succeeded below depth 3")
    let .ok () _ := runUnits 3 rows s | throw (IO.userError "evaluator exhausted at depth 3")
    let .fuel := Machine.runUnits 7 rows s | throw (IO.userError "machine succeeded below cost 8")
    let .ok () _ := Machine.runUnits 8 rows s | throw (IO.userError "machine exhausted at cost 8")

  let read := row pair 2
  if (readBudget? s [read]).isSome then throw (IO.userError "read before initialization")
  let some init := readBudget? s [row pair 1] | throw (IO.userError "missing initialization")
  unless (readBudget? init.next [read]).isSome do throw (IO.userError "read failed at reached cut")
  let early := [row pair 0, read, row pair 1]
  if (compare? s us early).isSome then throw (IO.userError "accepted early read")
  let .throw (.error .reference _) _ := runUnits 8 early s | throw (IO.userError "expected evaluator TDZ")
  let .throw (.error .reference _) _ := Machine.runUnits 8 early s | throw (IO.userError "expected machine TDZ")

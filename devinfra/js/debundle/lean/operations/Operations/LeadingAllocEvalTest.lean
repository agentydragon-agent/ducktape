module

import Operations.LeadingAllocEval
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def exercise (table key : String) (accept : Bool) : IO Unit := do
  let src := s!"const table = {table}; const key = {key}; const alias = table; export const pair = [key, alias];"
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs", [0,1,2,3], src)])
  let pair ← IO.ofExcept (checkProbePair p p)
  let a :: b :: tail := unitsOf pair.before.linked | throw (IO.userError "missing leading rows")
  let s := pair.before.ready
  for (u,v) in [(a,b),(b,a)] do
    let hit := LeadingAllocEval.check? s u v
    unless hit.isSome == accept do throw (IO.userError s!"table={table}, key={key}: expected {accept}")
    if let some ⟨law⟩ := hit then
      have _ := LeadingAllocEval.withTail law tail
      if (LeadingAllocEval.check? s u u).isSome then throw (IO.userError "accepted same occurrence")
      let .ok () _ := runUnits 32 ([u,v] ++ tail) s | throw (IO.userError "continuation failed")
      let .fuel := runUnits 1 [u,v] s | throw (IO.userError "unexpected early completion")

public def main : IO Unit := do
  exercise "7" "[11]" true
  exercise "7" "{id:11}" true
  exercise "[7]" "11" true
  exercise "[7]" "{id:11}" false
  exercise "7" "{[table]:11}" false
  exercise "7" "[table]" false
  exercise "7" "[[11]]" false

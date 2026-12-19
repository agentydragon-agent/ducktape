module

import Operations.LeadingAllocEval
import Operations.AlignedScalarFixture
import Operations.Graph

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

-- Inspect the same non-retained move as the last-use fixture. Compare both
-- real linked orders, including the alias read and the second allocation.
private def moved (table key allocName : String) : IO Unit := do
  let entry := "entry.mjs"
  let js := s!"const table = {table}; const key = {key}; const alias = table; export const pair = [key, alias];"
  let ast ← IO.ofExcept (NativeJs.resolveSource js)
  let file ← IO.ofExcept (GraphModule.fromAST entry ast.program (some ast.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let start ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let one ← IO.ofExcept ((start.apply (.move ⟨entry,"table.mjs",[0],.exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((one.apply (.move ⟨entry,"key.mjs",[1],.exact []⟩) []).mapError (·.reason))
  let plain ← IO.ofExcept ((s.inspectBatch [] [⟨entry,"alias.mjs",[2],.exact ["table.mjs"]⟩] [] .checked false).mapError (·.reason))
  let ready := plain.pair.before.ready
  let us := unitsOf plain.pair.before.linked
  let vs := unitsOf plain.pair.after.linked
  unless us.map (·.id) == [0,1,2,3] && vs.map (·.id) == [1,0,2,3] do
    throw (IO.userError "unexpected source or candidate order")
  let a :: b :: tail := us | throw (IO.userError "missing leading declarations")
  let some ⟨law⟩ := LeadingAllocEval.check? ready a b | throw (IO.userError "actual leading pair refused")
  have _ := LeadingAllocEval.withTail law tail
  if (LeadingAllocEval.check? {ready with jobs := #[.microtask .undef]} a b).isSome then
    throw (IO.userError "queue must start empty")
  let row := if allocName == "table" then a else b
  let some dest := row.env.vars.lookup allocName | throw (IO.userError "missing destination")
  let some region := ready.heap[row.id+1]? | throw (IO.userError "missing allocation region")
  let expected := Val.obj ⟨row.id+1,region.size⟩
  let .ok () l := runUnits 32 us ready | throw (IO.userError "source did not finish")
  let .ok () r := runUnits 32 vs plain.pair.after.ready | throw (IO.userError "candidate did not finish")
  unless (StateMatch.probe l r).isSome && (r.cellAt dest).bind Binding.value == some expected do
    throw (IO.userError "changed output state or fresh address")

public def main : IO Unit := do
  exercise "7" "[11]" true
  exercise "7" "{id:11}" true
  exercise "[7]" "11" true
  exercise "[7]" "{id:11}" false
  exercise "7" "{[table]:11}" false
  exercise "7" "[table]" false
  exercise "7" "[[11]]" false
  moved "7" "[11]" "key"
  moved "7" "{id:11}" "key"
  moved "[7]" "11" "table"

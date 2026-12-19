module

import Operations.LeadingAllocMachine
import Operations.Graph
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def fixture (table key : String) (allocFirst : Bool) (cost : Nat) : IO Unit := do
  let entry := "entry.mjs"
  let js := s!"const table = {table}; const key = {key}; const alias = table; export const pair = [key, alias];"
  let parsed ← IO.ofExcept (NativeJs.resolveSource js)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let start ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let tableMove ← IO.ofExcept ((start.apply (.move ⟨entry,"table.mjs",[0],.exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((tableMove.apply (.move ⟨entry,"key.mjs",[1],.exact []⟩) []).mapError (·.reason))
  let attempt ← IO.ofExcept ((s.inspectBatch [] [⟨entry,"alias.mjs",[2],.exact ["table.mjs"]⟩] [] .checked false).mapError (·.reason))
  let ready := attempt.pair.before.ready
  let [a,b,_,_] := unitsOf attempt.pair.before.linked | throw (IO.userError "missing source slots")
  unless (unitsOf attempt.pair.after.linked).map (·.id) == [b.id,a.id,2,3] do throw (IO.userError "not a leading inversion")
  let some ⟨_law⟩ := LeadingAllocMachine.check? ready a b | throw (IO.userError "missing pair law")
  let some ⟨_reverse⟩ := LeadingAllocMachine.check? ready b a | throw (IO.userError "missing reverse law")
  let allocRow := if allocFirst then a else b
  let scalar := if allocFirst then b else a
  let some dst := allocRow.env.vars.lookup (if allocFirst then "table" else "key") | throw (IO.userError "missing destination")
  let some allocs := ready.heap[allocRow.id+1]? | throw (IO.userError "missing allocation region")
  let expected := Val.obj ⟨allocRow.id+1,allocs.size⟩
  for n in [0, cost-1,cost,128] do
    match Machine.runUnits n [a,b] ready, Machine.runUnits n [b,a] ready with
    | .fuel, .fuel => unless n < cost do throw (IO.userError "late exhaustion")
    | .ok () l, .ok () r =>
      unless n ≥ cost && (StateMatch.probe l r).isSome &&
          (l.cellAt dst).bind Binding.value == some expected && l.jobs == ready.jobs do
        throw (IO.userError "changed ready state or allocation")
    | _, _ => throw (IO.userError "different leading results")
  -- Compare the full programs too, including the unchanged suffix in its
  -- actual module scopes and the original export. This is a bounded control.
  let some pub := (← IO.ofExcept (EntryExports.resolve entry attempt.pair.before.linked)).lookup "pair" |
    throw (IO.userError "missing original pair")
  let .ok () l := Machine.runProgram World.probe [] 128 s.installed | throw (IO.userError "source startup")
  let .ok () r := Machine.runProgram World.probe [] 128 attempt.candidate | throw (IO.userError "plain startup")
  unless (StateMatch.probe l r).isSome && ((r.cellAt pub).bind Binding.value matches some (.obj _)) do
    throw (IO.userError "changed startup state")
  let modified (e : Expr) : LinkedUnit := (scalar.id,.decl .const (if allocFirst then "key" else "table") e,scalar.env)
  for wrong in [modified (.arr [.num 2]), modified (.arr [.var "table"]), modified (.call (.var "f") [])] do
    if (LeadingAllocMachine.check? ready allocRow wrong).isSome then throw (IO.userError "unexpected exchange")
  if (LeadingAllocMachine.check? {ready with jobs := #[.microtask .undef]} a b).isSome then
    throw (IO.userError "transport erased a pending job")

public def main : IO Unit := do
  fixture "7" "[11]" false 10
  fixture "7" "{id:11}" false 12
  fixture "[7]" "11" true 10

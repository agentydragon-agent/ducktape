module

import Operations.MachineWritableSwap
import EsmSplit.CoreJS.Reachability

open CoreJS EsmSplit.Approaches.Operations

/-- Both calls queue a reaction. Redirecting the write before
[Await](https://tc39.es/ecma262/#sec-await) adds a path to moved through
the hoisted function object without changing the call site. -/
private def exercise (writesMoved : Bool) : IO Unit := do
  let target := if writesMoved then "moved" else "live"
  let start := Func.mk (.fixed "start") .asyncFn false [] [
    .expr (.assign (.var target) (.num 9)), .expr (.prim .awaitValue [.num 2]), .ret (.num 42)]
  let p := Program.single [.decl .let_ "live" (.num 0), .funDecl start,
    .decl .const "result" (.call (.var "start") []), .decl .var "moved" .undef]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "async link failed")
  let [seed, _, call, reset] := unitsOf linked | throw (IO.userError "missing call or reset")
  let some c := reset.env.vars.lookup "moved" | throw (IO.userError "missing moved")
  let some live := seed.env.vars.lookup "live" | throw (IO.userError "missing live")
  for (a, b) in [(call, reset), (reset, call)] do
    if (MachineWritableSwap.check? ready [seed] a b []).isSome == writesMoved then
      throw (IO.userError "reset exchange failed to distinguish the hidden capture")
  let .ok () early := Machine.runUnits 128 [seed, reset, call] ready
    | throw (IO.userError "early reset failed")
  let .ok () late := Machine.runUnits 128 [seed, call, reset] ready
    | throw (IO.userError "late reset failed")
  unless early.jobs.size == 1 && late.jobs.size == 1 do throw (IO.userError "expected suspension")
  let expected := if writesMoved then Val.num 9 else .undef
  unless early.cellAt c == some ⟨some expected, true⟩ && late.cellAt c == some ⟨some .undef, true⟩ do
    throw (IO.userError "wrong binding after moving the reset")
  let visible := some (Binding.mk (some (.num (if writesMoved then 0 else 9))) true)
  unless early.cellAt live == visible && late.cellAt live == visible do
    throw (IO.userError "lost the visible write")

public def main : IO Unit := do
  exercise false
  exercise true

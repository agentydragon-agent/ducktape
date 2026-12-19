module

import Operations.AlignedScalarFixture
import Operations.ArithmeticExchange

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows

/-- Both orders have the same full normal result at the boundary. The short
case exercises the larger, nested-assignment threshold even with area first. -/
private def boundary (s : State World.probe) (area posted : LinkedUnit) (api : List (Name × Addr))
    (run : Nat → List LinkedUnit → M World.probe Unit) (bound : Nat) : IO Unit := do
  for order in [[area,posted], [posted,area]] do
    let .fuel := run (bound-1) order s | throw (IO.userError "did not exhaust below boundary")
    let .ok () t := run bound order s | throw (IO.userError "did not finish at boundary")
    for (name,n) in [("area",(42 : Float)),("balance",15),("posted",15)] do
      let some a := api.lookup name | throw (IO.userError name)
      unless (t.cellAt a).bind Binding.value == some (.num n) do throw (IO.userError s!"wrong {name}")

public def main : IO Unit := do
  -- Switching let to const leaves disjoint area/posted footprints unchanged.
  for frozen in [false,true] do
    let k := if frozen then "const" else "let"
    let text := "export " ++ k ++ " balance=10; export const area=6*7; export const posted=(balance=balance+5);"
    let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",[0,1,2],text)])
    let pair ← IO.ofExcept (checkProbePair p p)
    let s := pair.before.ready
    let api ← IO.ofExcept (EntryExports.resolve p.entry pair.before.linked)
    let some dst := api.lookup "area" | throw (IO.userError "missing area")
    let init := row pair 0
    let area := row pair 1
    let posted := row pair 2
    for (run,n) in [(runUnits (W := World.probe),4), (Machine.runUnits,12)] do
      let .ok () ready := run 128 [init] s | throw (IO.userError "initialization failed")
      if !frozen then boundary ready area posted api run n
      for (state, kind) in (if frozen then [(s,ErrorKind.reference),(ready,.type)] else [(s,.reference)]) do
        let .throw (.error left _) t := run 128 [area,posted] state | throw (IO.userError "missing left throw")
        let .throw (.error right _) u := run 128 [posted,area] state | throw (IO.userError "missing right throw")
        unless left == kind && right == kind && (t.cellAt dst).bind Binding.value == some (.num 42) &&
            ((u.cellAt dst).bind Binding.value).isNone do throw (IO.userError "wrong abrupt state")

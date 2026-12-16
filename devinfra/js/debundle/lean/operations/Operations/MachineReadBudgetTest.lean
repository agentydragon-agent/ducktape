module

import Operations.MachineReadBudget

open CoreJS EsmSplit.Approaches.Operations

private def check (s : State World.probe) (u : LinkedUnit) (fuel : Nat) (expected : Float) :
    IO (State World.probe) := do
  let some step := MachineReadBudget.check? s u | throw (IO.userError "declaration refused")
  unless step.threshold == fuel do throw (IO.userError "wrong threshold")
  let .fuel := Machine.runUnits (fuel-1) [u] s | throw (IO.userError "completed too soon")
  let .ok () actual := Machine.runUnits fuel [u] s | throw (IO.userError "ran short")
  let .decl _ name _ := u.stmt | throw (IO.userError "expected declaration")
  for t in [actual, step.next] do
    let .ok (.num v) _ := readVar u.env name t | throw (IO.userError "missing result")
    unless v == expected && t.region == 0 do throw (IO.userError "wrong value or region")
  return step.next

public def main : IO Unit := do
  let field := Expr.get (.var "row") (.str "n")
  let sum := Expr.binary .add (.var "x") (.binary .mul field (.num 2))
  let p := Program.single [
    .decl .let_ "x" (.num 4), .decl .const "alias" (.var "x"),
    .decl .const "row" (.obj [.init (.str "n") (.num 3)]),
    .expr (.assign (.var "x") (.num 8)), .decl .const "result" sum]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "link failed")
  let [seed, copy, row, write, result] := unitsOf linked | throw (IO.userError "wrong schedule")
  if (MachineReadBudget.check? ready copy).isSome then throw (IO.userError "read through TDZ")
  let seeded ← check ready seed 4 4
  let copied ← check seeded copy 4 4
  let .ok () s := Machine.runUnits 32 [row, write] copied | throw (IO.userError "setup failed")
  discard <| check s result 16 14
  let some slot := result.env.vars.lookup "alias" | throw (IO.userError "alias missing")
  let shadow := {result.env with vars := ("x", slot) :: result.env.vars}
  discard <| check s (result.id, result.stmt, shadow) 16 10
  for e in [Expr.binary .add (.var "row") (.num 1), .get (.var "row") (.str "missing"),
            .binary .mul (.var "missing") (.num 2)] do
    if (MachineReadBudget.check? s (result.id, .decl .const "result" e, result.env)).isSome then
      throw (IO.userError "accepted unsafe conversion or unresolved read")

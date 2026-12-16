module

import Operations.MachineReadBudget

open CoreJS EsmSplit.Approaches.Operations

private def check (s : State World.probe) (u : LinkedUnit) (fuel : Nat) (expected : Val) :
    IO (State World.probe) := do
  let some step := MachineReadBudget.check? s u | throw (IO.userError "declaration refused")
  unless step.threshold == fuel do throw (IO.userError "wrong threshold")
  let .fuel := Machine.runUnits (fuel-1) [u] s | throw (IO.userError "completed too soon")
  let .ok () actual := Machine.runUnits fuel [u] s | throw (IO.userError "ran short")
  let .decl _ name _ := u.stmt | throw (IO.userError "expected declaration")
  for t in [actual, step.next] do
    let .ok v _ := readVar u.env name t | throw (IO.userError "missing result")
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
  let seeded ← check ready seed 4 (.num 4)
  let copied ← check seeded copy 4 (.num 4)
  let .ok () s := Machine.runUnits 32 [row, write] copied | throw (IO.userError "setup failed")
  discard <| check s result 16 (.num 14)
  let some slot := result.env.vars.lookup "alias" | throw (IO.userError "alias missing")
  let shadow := {result.env with vars := ("x", slot) :: result.env.vars}
  discard <| check s (result.id, result.stmt, shadow) 16 (.num 10)
  let stmt := fun e => Stmt.decl .const "result" e
  let neg := stmt (.unary .neg sum)
  discard <| check s (result.id, neg, result.env) 18 (.num (-14))
  discard <| check s (result.id, neg, shadow) 18 (.num (-10))
  let run := fun e => (result.id, stmt e, result.env)
  discard <| check s (run (.unary .pos field)) 10 (.num 3)
  discard <| check s (run (.unary .not (.var "row"))) 6 (.bool false)
  discard <| check s (run (.unary .void field)) 10 .undef
  if (MachineReadBudget.check? ready (run (.unary .void (.var "x")))).isSome then
    throw (IO.userError "skipped a throwing void operand")
  let withHost := s.assign slot (.host "opaque")
  if (MachineReadBudget.check? withHost (run (.unary .not (.var "alias")))).isSome then
    throw (IO.userError "assumed host truthiness across worlds")
  for e in [Expr.unary .neg (.var "row"), .unary .typeof (.var "x"), .unary .pos (.str "42"),
            .binary .add (.var "row") (.num 1), .get (.var "row") (.str "missing"),
            .binary .mul (.var "missing") (.num 2)] do
    if (MachineReadBudget.check? s (run e)).isSome then
      throw (IO.userError "accepted unsafe conversion or unresolved read")

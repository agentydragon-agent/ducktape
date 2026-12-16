module

import Operations.MachineReadBudget
import Operations.MachinePrefix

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
  let comma := Expr.seq (.var "x") (.binary .add (.var "x") (.num 1))
  discard <| check s (run comma) 11 (.num 9)
  let closedComma := Expr.seq (.num 1) (.num 2)
  let some closed := MachineReadBudget.closed? s result.env closedComma
    | throw (IO.userError "closed comma expression was refused")
  unless closed.cost == 4 && closed.value == .num 2 do
    throw (IO.userError "wrong closed comma result or cost")
  let .fuel := Machine.run 4 (.expr result.env closedComma, []) s
    | throw (IO.userError "closed comma completed below its read cost")
  let .ok (.val (.num 2)) _ := Machine.run 5 (.expr result.env closedComma, []) s
    | throw (IO.userError "closed comma did not return its right value")
  if (MachineReadBudget.check? ready (run (.unary .void (.var "x")))).isSome then
    throw (IO.userError "skipped a throwing void operand")
  let withHost := s.assign slot (.host "opaque")
  if (MachineReadBudget.check? withHost (run (.unary .not (.var "alias")))).isSome then
    throw (IO.userError "assumed host truthiness across worlds")
  if (MachineReadBudget.check? withHost (run (.cond (.var "alias") (.num 1) (.num 2)))).isSome then
    throw (IO.userError "assumed host truthiness when selecting a conditional arm")
  for e in [Expr.unary .neg (.var "row"), .unary .typeof (.var "x"), .unary .pos (.str "42"),
            .binary .add (.var "row") (.num 1), .get (.var "row") (.str "missing"),
            .binary .mul (.var "missing") (.num 2),
            .seq (.assign (.var "x") (.num 0)) (.num 2)] do
    if (MachineReadBudget.check? s (run e)).isSome then
      throw (IO.userError "accepted unsafe conversion or unresolved read")

  let conditionalProgram := Program.single [
    .decl .const "seed" (.obj []),
    .decl .const "alias" (.cond (.var "seed") (.var "seed") (.var "notSelected")),
    .decl .const "spare" (.num 5)]
  let .ok conditionalLinked conditionalReady :=
      link conditionalProgram (initialState World.probe conditionalProgram.regions [])
    | throw (IO.userError "conditional alias link failed")
  let [seedUnit, aliasUnit, spareUnit] := unitsOf conditionalLinked
    | throw (IO.userError "wrong conditional alias schedule")
  if (MachinePrefix.unitBudget? conditionalReady aliasUnit).isSome then
    throw (IO.userError "read a conditional alias before its seed initializer")
  if (MachinePrefix.checkBudget? conditionalReady [aliasUnit, seedUnit] [seedUnit, aliasUnit]).isSome then
    throw (IO.userError "moved a conditional alias ahead of its seed initializer")
  let .ok () seeded := Machine.runUnits 64 [seedUnit] conditionalReady
    | throw (IO.userError "conditional alias seed failed")
  let some budget := MachinePrefix.unitBudget? seeded aliasUnit
    | throw (IO.userError "conditional alias reader refused")
  unless budget.threshold == 7 do throw (IO.userError "wrong conditional alias threshold")
  let .fuel := Machine.runUnits 6 [aliasUnit] seeded
    | throw (IO.userError "conditional alias completed below its threshold")
  let .ok () actual := Machine.runUnits budget.threshold [aliasUnit] seeded
    | throw (IO.userError "conditional alias exhausted at its threshold")
  let .ok (.obj seedAddress) _ := readVar seedUnit.env "seed" actual
    | throw (IO.userError "conditional alias seed object is missing")
  let .ok (.obj aliasAddress) _ := readVar aliasUnit.env "alias" actual
    | throw (IO.userError "conditional alias object is missing")
  unless aliasAddress == seedAddress do throw (IO.userError "conditional alias lost object identity")
  unless (MachinePrefix.checkBudget? seeded [aliasUnit, spareUnit] [spareUnit, aliasUnit]).isSome do
    throw (IO.userError "refused moving a conditional alias past an independent initializer")

  let falseProgram := Program.single [
    .decl .const "selected" (.cond (.bool false) (.var "notSelected") (.num 5))]
  let .ok falseLinked falseReady := link falseProgram (initialState World.probe falseProgram.regions [])
    | throw (IO.userError "false conditional link failed")
  let [falseUnit] := unitsOf falseLinked | throw (IO.userError "wrong false conditional schedule")
  let some falseBudget := MachinePrefix.unitBudget? falseReady falseUnit
    | throw (IO.userError "false conditional did not skip its unselected arm")
  unless falseBudget.threshold == 7 do throw (IO.userError "wrong false conditional threshold")

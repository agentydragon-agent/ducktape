module

import Operations.MachinePrefix

open CoreJS EsmSplit.Approaches.Operations

private def write := Stmt.expr (.assign (.var "x") (.num 1))
private def fail := Stmt.throw (.num 2)

private def check (condition : Expr) (yes no : Stmt) (cost : Nat) : IO Unit := do
  let p := Program.single [.decl .let_ "x" (.num 0), .ite condition yes no,
    .decl .const "marker" (.num 2), .decl .const "snapshot" (.var "x")]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "link failed")
  let [seed, branch, marker, snapshot] := unitsOf linked | throw (IO.userError "schedule")
  let .ok () s := Machine.runUnits 4 [seed] ready | throw (IO.userError "setup")
  let some step := MachinePrefix.unitBudget? s branch | throw (IO.userError "branch refused")
  unless step.threshold == cost do throw (IO.userError "wrong threshold")
  for n in [:cost] do
    let .fuel := Machine.runUnits n [branch] s | throw (IO.userError "branch completed early")
  let .ok () actual := Machine.runUnits cost [branch] s | throw (IO.userError "branch exhausted")
  for t in [actual, step.next] do
    let .ok (.num x) _ := readVar branch.env "x" t | throw (IO.userError "missing result")
    unless x == 1 && t.region == 0 do throw (IO.userError "wrong branch state")
  unless (MachinePrefix.checkBudget? ready [seed, branch, marker] [marker, seed, branch]).isSome do
    throw (IO.userError "independent marker refused")
  if (MachinePrefix.checkBudget? s [branch, snapshot] [snapshot, branch]).isSome then
    throw (IO.userError "moved snapshot before write")
  let unit := fun e a b => (branch.id, Stmt.ite e a b, branch.env)
  let fromX := unit (.var "x") fail write
  let some slot := branch.env.vars.lookup "x" | throw (IO.userError "missing slot")
  for (state, u) in [(ready, fromX), (step.next, fromX), (s.assign slot (.host "opaque"), fromX),
      (s, unit (.assign (.var "x") (.num 0)) fail write), (s, unit (.bool true) fail write)] do
    if (MachinePrefix.unitBudget? state u).isSome then throw (IO.userError "unsafe branch accepted")

public def main : IO Unit := do
  check (.bool true) write fail 11
  check (.var "x") fail write 11
  check (.unary .not (.var "x")) (.ite (.str "") fail write) fail 16

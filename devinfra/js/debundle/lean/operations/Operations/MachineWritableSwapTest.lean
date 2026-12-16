module

import Operations.MachineWritableSwap

open CoreJS EsmSplit.Approaches.Operations

private def exercise (kind : DeclKind) : IO Unit := do
  let first := if kind == .var then Stmt.decl .const "seed" (.num 7)
    else .expr (.assign (.var "x") (.num 7))
  let p := Program.single [first, .decl .var "x" (.num 3), .decl kind "y" (.num 5),
    .throw (.binary .add (.var "x") (.var "y"))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "could not link literal declarations")
  let [pre, x, y, last] := unitsOf linked | throw (IO.userError "missing units")
  let some ⟨same⟩ := MachineWritableSwap.check? ready [pre] x y [last]
    | throw (IO.userError "rejected distinct literal writes")
  have _atBoundary := same World.probe [] 2
  let .throw (.num result) _ := Machine.runUnits 32 [pre, y, x, last] ready
    | throw (IO.userError "lost the abrupt tail")
  unless result == 8 do throw (IO.userError "wrong value after the swap")
  for n in [2, 3] do
    let .fuel := Machine.runUnits n [x,y] ready | throw (IO.userError "finished a literal too early")
  let .ok () _ := Machine.runUnits 4 [x,y] ready | throw (IO.userError "literal writes need four ticks")
  let some dest := x.env.vars.lookup "x" | throw (IO.userError "missing x")
  let alias := {y.env with vars := ("y", dest) :: y.env.vars}
  if (MachineWritableSwap.check? ready [] x (y.id, y.stmt, alias) []).isSome then
    throw (IO.userError "exchanged two writes to the same cell")
  if kind == .const then
    let some target := y.env.vars.lookup "y" | throw (IO.userError "missing y")
    let writeY : LinkedUnit := (y.id, .decl .var "y" (.num 5), y.env)
    if (MachineWritableSwap.check? ready [] x writeY []).isSome then
      throw (IO.userError "accepted a var write to an uninitialized cell")
    if (MachineWritableSwap.check? (ready.assign target (.num 1)) [] x writeY []).isSome then
      throw (IO.userError "accepted a var write to a read-only cell")

public def main : IO Unit := do
  exercise .const
  exercise .var

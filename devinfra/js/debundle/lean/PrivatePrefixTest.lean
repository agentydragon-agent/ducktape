module

import EsmSplit.CoreJS.StateMatch
import Operations.MachineOuterRequests

public section

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def program (init : Expr) (arg := "read") : Program :=
  Program.single [
    .funDecl (.mk (.fixed "read") .normal false [] [.ret (.num 7)]),
    .funDecl (.mk (.fixed "register") .normal false ["fn"] [.ret (.call (.var "fn") [])]),
    .decl .const "hidden" init,
    .decl .const "result" (.call (.var "register") [.var arg]),
    .throw (.var "result")]

private def numeric (flag : Bool) (arg : Expr) : Program :=
  Program.single [
    .funDecl (.mk (.fixed "id") .normal false ["x"] [.ret (.var "x")]),
    .decl .const "hidden" (.bool flag),
    .decl .const "result" (.call (.var "id") [arg]),
    .throw (.var "result")]

private structure Observation where
  hidden : Addr
  call : MachineOuter.Pending
  before : State World.probe
  after : State World.probe

private def observe (p : Program) (flag : Bool) (expected : Val) : IO Observation := do
  let link ← IO.ofExcept (checkLink p)
  let [(_, env)] := link.linked | throw (IO.userError "expected one module")
  let some hidden := env.vars.lookup "hidden" | throw (IO.userError "missing private binding")
  let some result := env.vars.lookup "result" | throw (IO.userError "missing result binding")
  let [(call, before)] := MachineOuter.requestsFrom Machine.call 100 (unitsOf link.linked) link.ready
    | throw (IO.userError "expected one outer call")
  let .throw value after := Machine.runProgram World.probe [] 100 p
    | throw (IO.userError "did not reach the throwing suffix")
  unless before.cellAt hidden == some ⟨some (.bool flag), false⟩ &&
      after.cellAt hidden == before.cellAt hidden && before.cellAt result == some ⟨none, false⟩ &&
      after.cellAt result == some ⟨some expected, false⟩ && value == expected do
    throw (IO.userError "wrong private initializer, result binding or suffix value")
  return ⟨hidden, call, before, after⟩

-- The callee and operands must agree. Only the private binding may
-- differ, both at dispatch and after the suffix reads the result.
private def checkPair (left right : Observation) : IO Unit := do
  unless left.call.site.callee == right.call.site.callee && left.call.site.args == right.call.site.args do
    throw (IO.userError "private initializer changed the call")
  let update := fun (s : State World.probe) => s.assign left.hidden (.bool true)
  unless left.hidden == right.hidden && (StateMatch.probe right.before (update left.before)).isSome &&
      (StateMatch.probe right.after (update left.after)).isSome do
    throw (IO.userError "call or suffix changed more than the private binding")

def main : IO Unit := do
  let left ← observe (program (.bool false)) false (.num 7)
  let right ← observe (program (.bool true)) true (.num 7)
  checkPair left right
  let literal ← observe (numeric false (.num 2)) false (.num 2)
  let sum ← observe (numeric true (.binary .add (.num 1) (.num 1))) true (.num 2)
  checkPair literal sum
  let changed ← observe (numeric true (.binary .add (.num 1) (.num 2))) true (.num 3)
  unless changed.call.site.args == [.num 3] do throw (IO.userError "wrong sum at dispatch")
  -- id(id(2)) passes the same number, but evaluating the inner call
  -- consumes fuel and allocates bindings before the outer dispatch.
  let nested ← observe (numeric true (.call (.var "id") [.num 2])) true (.num 2)
  unless nested.call.site.args == sum.call.site.args && nested.call.spare < sum.call.spare &&
      nested.before.cells != sum.before.cells do
    throw (IO.userError "lost the nested call's effects")
  let .throw (.error .type _) _ := Machine.runProgram World.probe [] 100 (program (.bool true) "hidden")
    | throw (IO.userError "called a boolean instead of the callback")
  let host := program (.prim (.globalRef "flag") [])
  let .unknown (.unansweredHostRef (.binding "flag")) _ := Machine.runProgram World.probe [] 100 host
    | throw (IO.userError "expected an unanswered prefix read")
  let link ← IO.ofExcept (checkLink host)
  unless (MachineOuter.requestsFrom Machine.call 100 (unitsOf link.linked) link.ready).isEmpty do
    throw (IO.userError "dispatched after an unanswered prefix read")

end

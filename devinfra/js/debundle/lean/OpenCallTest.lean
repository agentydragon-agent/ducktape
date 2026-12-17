module

import EsmSplit.CoreJS.TerminalCall
import Operations.MachineOuterRequests

public section

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink EsmSplit.Approaches.Operations

private def registration (abrupt : Bool) (arg : Expr) : List Stmt :=
  let invoke := Expr.call (.var "fn") []
  [.varDecl "live",
   .funDecl (.mk (.fixed "callback") .normal false []
     [.expr (.assign (.var "live") (.bool true)), .ret (.num 7)]),
   .funDecl (.mk (.fixed "register") .normal false ["fn"]
     [if abrupt then .throw invoke else .ret invoke]),
   .decl .const "result" (.call (.var "register") [arg])]

private def requests {p : Program} (link : CheckedLink p World.probe []) :=
  MachineOuter.requestsFrom Machine.call 102 (unitsOf link.linked) link.ready

private def checkReply (abrupt : Bool) : IO Unit := do
  let program := Program.single (registration abrupt (.var "callback"))
  let linked ← IO.ofExcept (checkLink program)
  let some site := terminalCall? linked | throw (IO.userError "missed the linked registration")
  let [(_, env)] := linked.linked | throw (IO.userError "expected the entry module")
  let [(call, before)] := requests linked | throw (IO.userError "expected one registration request")
  unless call.site.callee == site.callee && call.site.args == [site.argument] &&
      before.cellAt site.result == some ⟨none, false⟩ do
    throw (IO.userError "wrong registration operands or premature initialization")
  let .fuel := Machine.runProgram World.probe [] 4 program | throw (IO.userError "expected exhausted fuel")
  let state ← match abrupt, Machine.runProgram World.probe [] 102 program with
    | false, .ok () s =>
      let .ok (.num 7) _ := readCell site.result s | throw (IO.userError "missing normal result")
      pure s
    | true, .throw (.num 7) s =>
      let some ⟨none, false⟩ := s.cellAt site.result | throw (IO.userError "throw initialized result")
      pure s
    | _, _ => throw (IO.userError "unexpected registration outcome")
  let some (.bool true) := linkedValue state env "live" | throw (IO.userError "lost callback write")

private def checkPrefix (abrupt tdz : Bool) : IO Unit := do
  let arg := if tdz then "seen" else "live"
  let program := Program.single (registration abrupt (.var "callback") ++
    [.funDecl (.mk (.fixed "observe") .normal false ["input"]
       [.expr (.assign (.var "live") (.var "result")), .ret (.var "input")]),
     .decl .const "seen" (.call (.var "observe") [.var arg]),
     .throw (.var "seen")])
  let linked ← IO.ofExcept (checkLink program)
  let [(_, env)] := linked.linked | throw (IO.userError "expected the entry module")
  let (first, _) :: later := requests linked | throw (IO.userError "missing registration request")
  unless linkedValue linked.ready env "register" == some first.site.callee do
    throw (IO.userError "wrong first dispatch")
  let full := Machine.runProgram World.probe [] 102 program
  if abrupt || tdz then
    unless later.isEmpty do throw (IO.userError "reached observer after failure")
    let state ← match abrupt, full with
      | true, .throw (.num 7) s => pure s
      | false, .throw (.error .reference _) s => pure s
      | _, _ => throw (IO.userError "wrong exception before observer dispatch")
    let some (.bool true) := linkedValue state env "live" | throw (IO.userError "lost prefix write")
    if (linkedValue state env "seen").isSome then throw (IO.userError "initialized observer after failure")
    unless linkedValue state env "result" == (if abrupt then none else some (.num 7)) do
      throw (IO.userError "wrong registration result before failure")
    return
  let [(second, before)] := later | throw (IO.userError "expected one observer request")
  unless linkedValue before env "observe" == some second.site.callee &&
      second.site.args == [.bool true] && linkedValue before env "result" == some (.num 7) do
    throw (IO.userError "observer missed the callback write or registration result")
  let .throw (.bool true) s := full | throw (IO.userError "suffix did not throw the observed value")
  let some (.num 7) := linkedValue s env "live" | throw (IO.userError "observer lost first result")

def main : IO Unit := do
  checkReply false
  checkReply true
  checkPrefix false false
  checkPrefix true false
  checkPrefix false true
  let tdz := Program.single (registration false (.var "result"))
  let .throw (.error .reference _) _ := Machine.runProgram World.probe [] 102 tdz
    | throw (IO.userError "expected an argument read before initialization")
  let unanswered := Program.single (registration false (.prim (.globalRef "externalCallback") []))
  let .unknown (.unansweredHostRef (.binding "externalCallback")) _ :=
      Machine.runProgram World.probe [] 102 unanswered
    | throw (IO.userError "expected an unanswered host lookup before dispatch")
  for p in [tdz, unanswered] do
    let linked ← IO.ofExcept (checkLink p)
    unless (terminalCall? linked).isNone && (requests linked).isEmpty do
      throw (IO.userError "failed operand reached dispatch")
  let extra := Program.single (registration false (.var "callback") ++ [.throw .null])
  if (terminalCall? (← IO.ofExcept (checkLink extra))).isSome then
    throw (IO.userError "ignored a trailing executable unit")
  let .throw .null _ := Machine.runProgram World.probe [] 102 extra
    | throw (IO.userError "did not resume the trailing throw")

end

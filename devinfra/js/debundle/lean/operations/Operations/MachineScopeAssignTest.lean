module

import Operations.MachineScopeAssign
import Operations.MachineScopeCheck
import EsmSplit.CoreJS.LinkedPivotCheck

open CoreJS EsmSplit.Approaches.Operations
open MachineScope

private def assignment : Expr :=
  .assign (.member (.var "base") (.var "key")) (.get (.var "source") (.var "key"))

private theorem named (x : Name) : Scoped (.var x) := by
  intro w e e' agree k l ret
  exact OrderedGlobalRead.Immediate.eval (.named (agree.vars x (by simp [Expr.free]))) ret

example : Scoped assignment :=
  Scoped.assignMember (named _) (named _) (Scoped.get (named _) (named _))

-- The function may capture live bindings beyond those in the target.
example (f : Func) : Scoped (.assign (.member (.var "target") (.var "key")) (.func f)) := by
  apply Scoped.assignMember (named _) (named _)
  intro w e e' agree k l ret
  exact OrderedGlobalRead.Immediate.eval (.inlineFunc agree) ret

private def exercise (abrupt : Bool) : IO Unit := do
  let failRead := Func.mk (.fixed "") .normal false [] [.throw (.num 1)]
  let setter := Func.mk (.fixed "") .normal false ["v"] [
    .expr (.assign (.member .this (.str "seen")) (.var "v")),
    if abrupt then .throw (.num 9) else .ret (.num 2)]
  let read := Func.mk (.fixed "") .normal false [] [
    .expr (.assign (.var "base") (.obj [])),
    .expr (.assign (.var "key") (.str "other")),
    .ret (.num 7)]
  let program := Program.single [
    .decl .const "proto" (.obj [.getter (.str "slot") failRead, .setter (.str "slot") setter]),
    .decl .const "alias" (.obj [.proto (.var "proto")]),
    .decl .let_ "base" (.var "alias"),
    .decl .let_ "key" (.str "slot"),
    .decl .const "source" (.obj [.getter (.str "slot") read]),
    .decl .const "result" assignment,
    .ite (.binary .strictEq (.var "result") (.num 7))
      (.throw (.get (.var "alias") (.str "seen"))) (.throw (.num 3))]
  let .throw (.num v) _ := Machine.runProgram true World.probe [] 256 program
    | throw (IO.userError "missing inherited setter outcome")
  unless v == (if abrupt then 9 else 7) do
    throw (IO.userError "wrong assignment result, receiver or abrupt completion")

private def checkScopes (expr : Expr) : IO Unit := do
  let stmt := Stmt.decl .const "result" expr
  let units (x y outer : Addr) : List LinkedUnit :=
    [(0, stmt, { vars := [("x", x), ("y", y), ("x", outer), ("result", ⟨1, 3⟩)],
                 this := .undef })]
  let x : Addr := ⟨1, 0⟩
  let y : Addr := ⟨1, 1⟩
  let other : Addr := ⟨1, 2⟩
  let matchesScope := fun us => (LinkedBehavior.sameUnits? (units x y other) us).isSome
  unless supported stmt && matchesScope (units x y y) do
    throw (IO.userError "a hidden outer binding changed the assignment")
  if matchesScope (units other y x) || matchesScope (units x other y) then
    throw (IO.userError "accepted a redirected assignment target or operand")

private def names : IO Unit := do
  let set := fun rhs => Expr.assign (.var "x") rhs
  let add := fun rhs => Expr.assignOp (.var "x") .add rhs
  checkScopes (set (.var "y"))
  checkScopes (add (.var "y"))
  let run := fun stmts => Machine.runProgram true World.probe [] 128 (.single stmts)
  -- x += (x = 5) uses the old 2 and stores and returns 7.
  let .throw (.num n) _ := run [.decl .let_ "x" (.num 2),
      .decl .const "result" (add (set (.num 5))), .throw (.binary .add (.var "result") (.var "x"))]
    | throw (IO.userError "missing compound result")
  unless n == 14 do throw (IO.userError "lost the saved value or the write")
  let fail := Expr.call (.func (.mk (.fixed "") .normal false [] [.throw (.num 17)])) []
  let later := Stmt.decl .let_ "x" (.num 1)
  let .throw (.num _) _ := run [.expr (set fail), later]
    | throw (IO.userError "simple assignment read the target before the RHS")
  let .throw (.error .reference _) _ := run [.expr (add fail), later]
    | throw (IO.userError "compound assignment evaluated the RHS before the TDZ read")
  for op in [set, add] do
    let .throw (.error .type _) _ := run [.decl .const "x" (.num 1), .expr (op (.num 2))]
      | throw (IO.userError "wrote a constant binding")
    let .throw (.num _) _ := run [.decl .const "x" (.num 1), .expr (op fail)]
      | throw (IO.userError "a failed write masked an abrupt RHS")
    if (check (op (.prim .awaitValue [.num 1]))).isSome then
      throw (IO.userError "accepted a suspending assignment operand")

public def main : IO Unit := do
  names
  exercise false
  exercise true

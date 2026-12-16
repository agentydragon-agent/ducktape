module

import Operations.MachineScopeCheck

open CoreJS EsmSplit.Approaches.Operations.MachineScope

private def save (value : Expr) : Stmt := .expr (.assign (.var "result") value)

private def expect (label : String) (stmt : Stmt) (expected : Float) : IO Unit := do
  unless supported stmt do throw (IO.userError s!"{label}: scope check failed")
  let program := Program.single [
    .decl .let_ "result" (.num 0), .decl .const "err" (.num 10), stmt,
    .throw (.binary .add (.var "result") (.var "err"))]
  let .throw (.num actual) _ := Machine.runProgram true World.probe [] 192 program
    | throw (IO.userError s!"{label}: expected numeric result")
  unless expected == actual do throw (IO.userError s!"{label}: got {actual}")

public def main : IO Unit := do
  let construct := Expr.new (.prim (.globalRef "RegExp") []) [.str "x", .str "g"]
  unless supported (.tryCatch (.block [save construct]) none
      (.block [save (.regexp ⟨"x", "g"⟩)])) do
    throw (IO.userError "constructor with literal fallback")
  expect "normal skips catch" (.tryCatch (.block [save (.num 2)]) none
    (.block [save (.num 9)])) 12
  expect "unbound catch keeps prior effects" (.tryCatch
    (.block [save (.num 1), .throw (.num 3), save (.num 9)]) none
    (.block [save (.binary .add (.var "result") (.num 4))])) 15
  expect "catch shadows outer binding" (.tryCatch (.block [.throw (.num 3)]) (some "err")
    (.block [.decl .const "copy" (.var "err"), save (.var "copy")])) 13
  expect "rethrow reaches outer catch" (.tryCatch
    (.block [.tryCatch (.block [.throw (.num 1)]) none (.block [.throw (.num 7)])])
    (some "err") (.block [save (.var "err")])) 17
  expect "skip throwing alternate" (.ite (.num 1) (save (.num 6)) (.throw (.num 3))) 16
  expect "choose alternate" (.ite (.num 0) (.throw (.num 3)) (save (.num 8))) 18
  expect "catch throwing test" (.tryCatch
    (.ite (.var "missing") (save (.num 1)) (save (.num 2))) none (save (.num 7))) 17
  let pause := Stmt.expr (.prim .awaitValue [.var "pending"])
  if supported (.tryCatch (.block []) none (.block [pause])) then
    throw (IO.userError "accepted a handler that could retain the stack")

module

import Operations.MachineScopeCheck

open CoreJS EsmSplit.Approaches.Operations.MachineScope

private def visit (values : List Expr) (body : Expr) : Stmt :=
  .loop [.expr (.seq (.assign (.var "i") (.num 0)) (.assign (.var "rows") (.arr values)))]
    (.binary .lt (.var "i") (.get (.var "rows") (.str "length")))
    (.assignOp (.var "i") .add (.num 1)) (.expr body) false

private def expect (values : List Expr) (expected : Float) : IO Unit := do
  -- The parameter shadows the loop index; the sum is a live capture.
  let add := Expr.func (.mk (.fixed "") .normal false ["i"]
    [.ite (.binary .lt (.var "i") (.num 0)) (.throw (.var "sum"))
      (.expr (.assignOp (.var "sum") .add (.var "i")))])
  let step := Expr.seq (.assign (.var "item") (.get (.var "rows") (.var "i")))
    (.call (.var "add") [.var "item"])
  let stmt := visit values step
  unless supported stmt do throw (IO.userError "rejected expression loop")
  let p := Program.single [
    .decl .let_ "i" .undef, .decl .let_ "rows" .undef, .decl .let_ "item" .undef,
    .decl .let_ "sum" (.num 0), .decl .const "add" add, stmt,
    .throw (.binary .add (.var "sum") (.num 100))]
  let .throw (.num n) _ := Machine.runProgram true World.probe [] 512 p
    | throw (IO.userError "expected loop result")
  unless n == expected do throw (IO.userError s!"expected {expected}, got {n}")

public def main : IO Unit := do
  expect [] 100
  expect [.num 7, .num 3] 110
  expect [.num 7, .num (-1), .num 3] 7
  if supported (visit [.num 1] (.prim .awaitValue [.var "i"])) then
    throw (IO.userError "accepted a loop with a suspending body")
  if supported (.loop [.decl .let_ "i" (.num 0)] (.bool false) .undef (.expr .undef) false) then
    throw (IO.userError "accepted a loop with per-iteration bindings")

module

import EsmSplit.CoreJS.Fragment
import EsmSplit.CoreJS.MachineResetRoots

open CoreJS

/-- Link a real scope. The final declaration identifies the target, but its
own assignment is outside the checked prefix and call sequence. -/
private def check (label : String) (window : List Stmt) (expected : Bool) : IO Unit := do
  let p := Program.single (window ++ [.decl .var "moved" .undef])
  let .ok linked s := link p (initialState World.probe p.regions [])
    | throw <| IO.userError s!"{label}: failed to link"
  let pivot :: rev := ((unitsOf linked).filter fun u => !u.stmt.inert).reverse
    | throw <| IO.userError s!"{label}: missing reset"
  let some c := pivot.env.vars.lookup "moved"
    | throw <| IO.userError s!"{label}: missing target"
  unless (Machine.checkResetRoots? s c rev.reverse).isSome == expected do
    throw <| IO.userError s!"{label}: expected isolation = {expected}"

private def call (dest name : Name) (args : List Expr := []) : Stmt :=
  .decl .const dest (.call (.var name) args)

public def main : IO Unit := do
  let write := Stmt.expr (.assign (.var "moved") (.num 9))
  let asyncWindow := fun body => [
    Stmt.funDecl (.mk (.fixed "start") .asyncFn false []
      (body ++ [.ret (.prim .awaitValue [.num 2])])),
    call "result" "start"]
  check "suspension" (asyncWindow []) true
  check "write before suspension" (asyncWindow [write]) false

  let registration := fun params => [
    Stmt.funDecl (.mk (.fixed "register") .normal false ["cb"]
      [.ret (.call (.var "cb") [.bool true])]),
    Stmt.funDecl (.mk (.fixed "reader") .normal false params [write]),
    Stmt.decl .const "saved" (.var "register"),
    call "result" "saved" [.var "reader"]]
  check "shadowed parameter" (registration ["moved"]) true
  check "captured target" (registration ["next"]) false

  let chain := fun middle => [
    Stmt.funDecl (.mk (.fixed "oracle") .normal false ["cb"] [.ret (.call (.var "cb") [])]),
    Stmt.funDecl (.mk (.fixed "first") .normal false [] [.ret .undef]),
    Stmt.funDecl (.mk (.fixed "middle") .normal false [] [middle]),
    Stmt.funDecl (.mk (.fixed "last") .normal false [] [.ret .undef]),
    call "a" "oracle" [.var "first"], call "b" "oracle" [.var "middle"],
    call "c" "oracle" [.var "last"]]
  check "throwing callback" (chain (.throw (.str "stop"))) true
  check "middle callback reads target" (chain (.ret (.var "moved"))) false
  check "prefix writes target" (write :: chain (.ret .undef)) false

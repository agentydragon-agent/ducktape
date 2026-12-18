module

import EsmSplit.CoreJS.Machine
import EsmSplit.CoreJS.PrivateChain

public section

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink.PrivatePrefix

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

private def testNumbers : IO Unit := do
  let p := numeric false (.num 2)
  let q := numeric true (.binary .add (.num 1) (.num 1))
  let l ← IO.ofExcept (checkLink p)
  let r ← IO.ofExcept (checkLink q)
  let some e := check l r .numeric | throw (IO.userError "missed equivalent numeric arguments")
  have _pair := e.pair World.probe [] 95
  let some _ := HoistedFunctionLink.PrivateChain.check e ⟨l, r⟩ World.probe []
    | throw (IO.userError "numeric pair failed private chain eligibility")
  -- Isolation accepts the pair, but computing the sum costs four more ticks.
  for fuel in [17, 18, 19, 20, 21, 22, 100] do
    let .throw (.num 2) t := Machine.runProgram World.probe [] fuel p
      | throw (IO.userError "literal lost the suffix throw")
    unless (t.cellAt e.cell).bind Binding.value == some (.bool false) do
      throw (IO.userError "wrong private initializer")
    match Machine.runProgram World.probe [] fuel q with
    | .fuel => unless fuel < 21 do throw (IO.userError "sum exhausted after its cutoff")
    | .throw (.num 2) u =>
      unless fuel ≥ 21 && (u.cellAt e.cell).bind Binding.value == some (.bool true) &&
          (StateMatch.probe (t.assign e.cell (.bool true)) u).isSome do
        throw (IO.userError "unexpected private replay or budget")
    | _ => throw (IO.userError "unexpected sum outcome")
  for arg in [Expr.binary .add (.num 1) (.num 2), .call (.var "id") [.num 2]] do
    let other ← IO.ofExcept (checkLink (numeric true arg))
    if (check l other .numeric).isSome then throw (IO.userError "accepted unequal or nested call argument")

def main : IO Unit := do
  testNumbers
  let l ← IO.ofExcept (checkLink (program (.bool false)))
  let r ← IO.ofExcept (checkLink (program (.bool true)))
  let some e := check l r | throw (IO.userError "did not match distinct literal prefixes")
  have _pair := e.pair World.probe [] 96
  for flag in [false, true] do
    let .throw (.num 7) final := Machine.runProgram World.probe [] 100 (program (.bool flag))
      | throw (IO.userError "lost callback or suffix")
    unless (final.cellAt e.cell).bind Binding.value == some (.bool flag) do
      throw (IO.userError "wrong private cell")
  let changed ← IO.ofExcept (checkLink (program (.bool true) "hidden"))
  if (check l changed).isSome then throw (IO.userError "accepted changed dispatch argument")
  let host := program (.prim (.globalRef "flag") [])
  let .unknown (.unansweredHostRef (.binding "flag")) _ := Machine.runProgram World.probe [] 100 host
    | throw (IO.userError "expected an unanswered prefix read")
  if (check l (← IO.ofExcept (checkLink host))).isSome then
    throw (IO.userError "accepted an interacting prefix")

end

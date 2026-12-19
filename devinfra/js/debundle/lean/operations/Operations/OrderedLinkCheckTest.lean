module

import Operations.OrderedLinkCheck
import EsmSplit.CoreJS.StateMatch

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def inspect (p q : Program) (detail := true) := do
  let pair ← checkProbePair p q
  let some ⟨ready⟩ := StateMatch.probe pair.before.ready pair.after.ready | throw "changed initialized link"
  return OrderedLinkCheck.check pair (OrderedMachine.scheduleRows pair) ready detail

private def program (rows : List (Nat × Stmt)) : Program := ⟨"entry",[⟨"entry",[],rows,[]⟩]⟩

public def main : IO Unit := do
  let idle := (1, Stmt.varDecl "x")
  let paused := (0, Stmt.expr (.prim (.await .discard) [.var "x"]))
  let tail := (2, Stmt.expr (.num 3))
  let p := program [paused,idle,tail]
  let q := program [paused,tail,idle]
  let .ok (some ⟨⟨_exports,cut⟩⟩) ← IO.ofExcept (inspect p q) | throw (IO.userError "lost common first tick")
  have _runs (w : World) (d : Display) (n : Nat) :
      Machine.runProgram w d n p = Machine.runProgram w d n q :=
    MachineCheckpoint.transfer (cut w d n)
  let .ok none ← IO.ofExcept (inspect p (program [idle,paused,tail])) |
    throw (IO.userError "dropping the first inert row hid a one-tick difference")
  -- An equal-valued but redirected import must diagnose the free cell,
  -- not an order or syntax mismatch. Turning off detail only hides the reason.
  let dep : Module := ⟨"dep",[],[(0,.decl .const "a" (.num 7)), (1,.decl .const "b" (.num 7))],
    [("a","a"),("b","b")]⟩
  let reads (name : String) : Program := ⟨"entry",[dep,⟨"entry",[⟨"dep",[(name,"x")]⟩],
    [(2,.decl .const "v" (.var "x"))],[("v","v")]⟩]⟩
  for detail in [false,true] do
    let .error why ← IO.ofExcept (inspect (reads "a") (reads "b") detail) | throw (IO.userError "accepted redirected cell")
    unless why.scheduleDifference == (if detail then some (.scopeBinding 2 2 "x") else none) do
      throw (IO.userError why.reason)

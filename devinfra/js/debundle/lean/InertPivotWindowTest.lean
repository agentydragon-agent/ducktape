module

import EsmSplit.CoreJS.LinkedPivotCertificate

open CoreJS CoreJS.LinkedBehavior

private def program (body : List (Nat × Stmt)) : Program :=
  ⟨"main", [⟨"main", [], body, []⟩]⟩

private def emit (v : Bool) : Stmt := .expr (.prim .log [.bool v])

public def main : IO Unit := do
  let idle := (0, Stmt.varDecl "x")
  let a := (1, emit true)
  let b := (2, emit false)
  let src := program [idle, a, b]
  let moved := program [a, idle, b]
  let reversed := program [b, idle, a]
  unless (checkStructuralSchedule [] src moved {}).isOk do
    throw (IO.userError "moving a hoisted declaration across a log was refused")
  unless (checkStructuralSchedule [] src reversed {}).isError do
    throw (IO.userError "filtering the declaration admitted reversed logs")
  let ready := initialState World.probe 1 []
  let row : LinkedUnit := (0, idle.2, { vars := [], this := .undef })
  let .fuel := runUnits 0 [row] ready | throw (IO.userError "inert row did not consume fuel")
  let .ok () _ := runUnits 0 [] ready | throw (IO.userError "empty schedule exhausted")

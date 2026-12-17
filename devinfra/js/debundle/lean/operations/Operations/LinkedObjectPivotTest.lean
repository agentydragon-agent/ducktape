module

import Operations.ExchangeTransfer
import Operations.Schedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def program (body : List (Nat × Stmt)) :=
  Program.mk "entry" [⟨"entry", [], body, [("box", "box")]⟩]

public def main : IO Unit := do
  let init := (0, Stmt.decl .const "seed" (.num 7))
  let read := (1, Stmt.expr (.var "seed"))
  let obj := (2, Stmt.decl .const "box" (.obj [.init (.str "tag") (.num 1)]))
  let p := program [init, read, obj]
  let q := program [init, obj, read]
  let pair ← IO.ofExcept (checkProbePair p q)
  let .exchanged _ verdict _ plan ← IO.ofExcept (checkLinkedMove [] pair true)
    | throw (IO.userError "expected an exchange")
  IO.println s!"object pivot strength {verdict.strength.label}, family {(plan.checkedFor? pair).isSome}"
  let .script work steps := plan | throw (IO.userError "object pivot already has a saved family")
  let atBound (k : Nat) := MachineRoute.before? [] pair.before pair.after k (some (.script work steps))
  IO.println s!"script {reprStr steps}, beforeJobs at 8: {(atBound 0).isSome}, at 12: {(atBound 4).isSome}"
  unless steps == some [1] do throw (IO.userError "expected the swap after the seed")
  for fuel in [0,3,4,8,11,12] do
    for (rows,ready) in [(unitsOf pair.before.linked, pair.before.ready),
        (unitsOf pair.after.linked, pair.after.ready)] do
      match Machine.runUnits fuel rows ready with
      | .fuel => unless fuel < 12 do throw (IO.userError "object did not finish at twelve ticks")
      | .ok () _ => unless fuel == 12 do throw (IO.userError "unbudgeted object allocation")
      | _ => throw (IO.userError "unexpected object completion")

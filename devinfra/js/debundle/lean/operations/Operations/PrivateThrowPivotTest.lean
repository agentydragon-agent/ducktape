module

import Operations.Schedule
import EsmSplit.CoreJS.SuspendingEquivalence

open CoreJS CoreJS.LinkedBehavior CoreJS.LinkedBehavior.JobObservation
open CoreJS.Machine.Suspending EsmSplit.Approaches.Operations

private def program (advanced : Bool) (v : Expr) : Program :=
  let stop := (0, Stmt.throw v)
  let init := (1, Stmt.decl .const "hidden" (.bool true))
  ⟨"entry", [⟨"entry", [], if advanced then [init, stop] else [stop, init], []⟩]⟩

/-- Even the weakest machine comparison preserves a user throw. Changing
fuel cannot turn a completed reference error into the Boolean throw. -/
private theorem different {p q : Program} {i j : Nat} {s t : State World.probe} {msg : String}
    (source : Machine.runProgram World.probe [] i p = .throw (.error .reference msg) s)
    (target : Machine.runProgram World.probe [] j q = .throw (.bool true) t) :
    ¬ Equivalent .endings (HostPromise.Worlds []) p q := by
  intro eq
  have left : Ends World.probe [] p (.throw (.error .reference msg) s) :=
    ⟨i, source, by simp⟩
  have right : Reaches World.probe [] q (.user (.bool true)) (snapshot t (.bool true)) :=
    reaches_iff_run.mpr ⟨j, by rw [target]; exact ⟨rfl, rfl⟩⟩
  have admit : HostPromise.Worlds [] World.probe := by simp [HostPromise.Worlds]
  have impossible := (reaches_iff left).mp ((eq.2 (.bool true) _ admit [] _).mpr right)
  cases impossible.1

public def main : IO Unit := do
  let p := program false (.var "hidden")
  let q := program true (.var "hidden")
  let pair ← IO.ofExcept (checkProbePair p q)
  let [(_, env)] := pair.before.linked | throw (IO.userError "missing private scope")
  let some c := env.vars.lookup "hidden" | throw (IO.userError "missing private binding")
  if (checkLinkedMove [] pair true).isOk then
    throw (IO.userError "accepted a throw that reads the moved declaration")
  for n in [:4] do
    for prog in [p, q] do
      let .fuel := Machine.runProgram World.probe [] n prog
        | throw (IO.userError "premature private throw")
  match src : Machine.runProgram World.probe [] 4 p, dst : Machine.runProgram World.probe [] 4 q with
  | .throw (.error .reference msg) s, .throw (.bool true) t =>
    have _refused := different src dst
    unless msg == "cannot access 'hidden' before initialization" &&
        s.cellAt c == some ⟨none, false⟩ && t.cellAt c == some ⟨some (.bool true), false⟩ do
      throw (IO.userError "wrong TDZ diagnostic or binding")
  | _, _ => throw (IO.userError "expected a reference error and a Boolean throw")

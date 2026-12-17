module

import Operations.MachinePrivateQueue
import EsmSplit.CoreJS.LinkWorld

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

/-- A host that queues the callback it is handed and answers the caller.
Both invocations go through the machine's ordinary request protocol. -/
private def scheduler : World where
  σ := Unit
  init := ()
  step := fun _ _ _ _ => (.unknown "unexpected primitive call", ())
  talk := fun
    | .host "defer" _ [.handle k] false, _ => (.enqueueMicrotask (.handle k), ())
    | .value (.prim .undef), _ => (.done (.prim .undef), ())
    | _, _ => (.unknown "unexpected scheduling request", ())

private instance : DecidableEq scheduler.σ := inferInstanceAs (DecidableEq Unit)

private def program (flag capture : Bool) : Program :=
  let value := if capture then Expr.var "hidden" else .num 7
  let nested := Expr.func (.mk (.fixed "") .normal false [] [.throw value])
  let first := Expr.func (.mk (.fixed "") .normal false [] [.expr (.call (.var "defer") [nested])])
  Program.single [
    .decl .const "hidden" (.bool flag),
    .decl .const "defer" (.host "defer"),
    .decl .const "first" first,
    .decl .const "result" (.call (.var "defer") [.var "first"]),
    .decl .const "published" (.var "result")]

private def site (p : Program) : Except String (MachineSites.Cursor p scheduler [] 113 .lexical) := do
  MachineSites.first ((← checkLink p).forWorld scheduler []) 113 3 .lexical

/-- Only the descendant reads the private binding in the negative case.
The original job handles and the public suffix agree either way. -/
private def check (capture : Bool) : IO Unit := do
  let p := program false capture
  let q := program true capture
  let left ← IO.ofExcept (site p)
  let right ← IO.ofExcept (site q)
  let hidden : Addr := ⟨1, 0⟩
  let result := MachinePrivate.checkQueued left.reached right.reached hidden (.bool true) []
  if capture then
    let .error "call can reach the private region" := result
      | throw (IO.userError "accepted a private capture or refused for the wrong reason")
  else
    let ⟨_proof⟩ ← IO.ofExcept result
    pure ()
  let .ok () before := left.cut.resume left.cut.production | throw (IO.userError "lost the public suffix")
  let .ok () other := right.cut.resume right.cut.production | throw (IO.userError "lost the changed suffix")
  unless before.jobs == other.jobs && before.jobs.size == 1 do throw (IO.userError "different initial queues")
  let .error "checkpoint traversal exhausted with pending jobs" := Machine.CheckedQueue.check 128 1 1 before
    | throw (IO.userError "ignored the job scheduled by the callback")
  for (input, flag) in [(p, false), (q, true)] do
    let .unknown (.model "uncaught exception in queueMicrotask callback") final :=
        Machine.runProgram scheduler [] 128 input | throw (IO.userError "lost the callback error")
    let expected := if capture then Val.bool flag else .num 7
    unless final.jobs.isEmpty && final.microtaskErrors == #[expected] &&
        final.cellAt hidden == some ⟨some (.bool flag), false⟩ &&
        final.cellAt left.cut.result == some ⟨some .undef, false⟩ do
      throw (IO.userError "incorrect callback, private binding or published result")

public def main : IO Unit := do
  check false
  check true

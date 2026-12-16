module

import EsmSplit.CoreJS.MachineExtentAll

open CoreJS

/-- The catch parameter shadows the uninitialized outer constant. Before
Await the handler updates the captured var. After Await the same write
expression reads the now initialized outer binding. -/
public def main : IO Unit := do
  let write := Stmt.expr (.assign (.var "live") (.var "later"))
  let start := Expr.func (.mk (.fixed "start") .asyncFn false ["value"] [
    .tryCatch (.throw (.var "value")) (some "later") write,
    .expr (.prim .awaitValue [.null]), write])
  let p := Program.single [
    .varDecl "live", .decl .const "result" (.call start [.num 7]), .decl .const "later" (.num 9)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "failed to link async initializer")
  let [decl, call, init] := unitsOf linked | throw (IO.userError "missing declarations")
  let some live := call.env.vars.lookup "live" | throw (IO.userError "missing var")
  let some later := call.env.vars.lookup "later" | throw (IO.userError "missing lexical binding")
  match hit : Machine.runUnits 128 [decl, call] ready with
  | .ok () paused =>
    if old : ready.cellAt live = some ⟨some .undef, true⟩ then
      have _live := Machine.Extent.bindings hit old
      pure ()
    else throw (IO.userError "expected an initialized var")
    if tdz : ready.cellAt later = some ⟨none, false⟩ then
      have _lexical := Machine.Extent.bindings hit tdz
      pure ()
    else throw (IO.userError "expected an uninitialized constant")
    unless paused.jobs.size == 1 && paused.cellAt live == some ⟨some (.num 7), true⟩ &&
        paused.cellAt later == some ⟨none, false⟩ do
      throw (IO.userError "lost the caught value or initialized the shadowed binding")
    let .ok () initialized := Machine.runUnits 128 [init] paused
      | throw (IO.userError "failed to initialize the outer constant")
    unless initialized.cellAt later == some ⟨some (.num 9), false⟩ do
      throw (IO.userError "lexical initialization changed the binding")
    let .ok () done := Machine.drainJobs 128 128 initialized | throw (IO.userError "failed to resume")
    unless done.jobs.isEmpty && done.cellAt live == some ⟨some (.num 9), true⟩ do
      throw (IO.userError "resumed with the wrong captured binding")
  | _ => throw (IO.userError "async prefix did not complete")

module

import Operations.MachineWritable

open CoreJS EsmSplit.Approaches.Operations

public def main : IO Unit := do
  let write := Stmt.expr (.assign (.var "x") (.num 7))
  let p := Program.single [
    .decl .const "object" (.obj [.init (.str "key") (.num 1)]),
    write, .decl .const "copy" (.var "x"), .decl .var "x" (.num 9)]
  let .ok linked s := link p (initialState World.probe p.regions [])
    | throw (IO.userError "failed to link hoisted var")
  let [obj, put, copy, init] := unitsOf linked | throw (IO.userError "missing units")
  let some c := init.env.vars.lookup "x" | throw (IO.userError "missing hoisted binding")
  let pre := [obj, put, copy]
  let some ⟨true, _⟩ := MachineWritable.check c pre (.bound true true)
    | throw (IO.userError "rejected a prefix with a live reassignment")
  let some ⟨some old, true⟩ := s.cellAt c | throw (IO.userError "var not writable at link time")
  let .ok () t := Machine.runUnits 32 pre s | throw (IO.userError "prefix stopped")
  unless old == .undef && t.cellAt c == some ⟨some (.num 7), true⟩ do
    throw (IO.userError "prefix did not replace the hoisted value")
  let .ok () final := Machine.runUnits 4 [init] t | throw (IO.userError "later var write failed")
  unless final.cellAt c == some ⟨some (.num 9), true⟩ do
    throw (IO.userError "lost the initializer write")
  -- An assignment to a shadowing local cannot initialize the outer binding.
  let some other := init.env.vars.lookup "copy" | throw (IO.userError "missing lexical binding")
  let shadow := {put.env with vars := ("x", other) :: put.env.vars}
  if (MachineWritable.check c [obj, (put.id, write, shadow), copy] (.bound false true)).isSome then
    throw (IO.userError "treated a different binding as the hoisted cell")
  let .throw (.error .reference _) _ := Machine.runUnits 32 [(put.id, write, shadow)] s
    | throw (IO.userError "write before lexical initialization did not throw")
  let .throw (.error .type _) _ := Machine.runUnits 32 [(put.id, write, shadow)] t
    | throw (IO.userError "write to a constant did not throw")

  let arrays := Program.single [
    .decl .const "seed" (.arr [.num 32]),
    .decl .let_ "peer" (.prim (.sparseArray [0]) [.undef]),
    .decl .var "reset" (.arr [])]
  let .ok linked start := link arrays (initialState World.probe arrays.regions [])
    | throw (IO.userError "failed to link array declarations")
  let [seed, peer, reset] := unitsOf linked | throw (IO.userError "missing arrays")
  let some a := seed.env.vars.lookup "seed" | throw (IO.userError "missing seed")
  let some b := peer.env.vars.lookup "peer" | throw (IO.userError "missing peer")
  let some d := reset.env.vars.lookup "reset" | throw (IO.userError "missing reset")
  -- A block falls outside the recognized top-level stores.
  let effect : LinkedUnit :=
    (reset.id, .block [.expr (.assign (.var "reset") (.var "reset"))], reset.env)
  let pre := [effect, seed, effect, peer, reset]
  let some ⟨false, _⟩ := MachineWritable.check a pre (.bound false false)
    | throw (IO.userError "lost immutable dense array")
  let some ⟨true, _⟩ := MachineWritable.check b pre (.bound false true)
    | throw (IO.userError "lost mutable sparse array")
  let some ⟨true, _⟩ := MachineWritable.check d pre .unknown
    | throw (IO.userError "successful var store requires a writable destination")
  if (MachineWritable.check a pre .unknown).isSome then
    throw (IO.userError "lexical initialization assumed an existing binding")
  if (MachineWritable.check b [seed] (.bound false true)).isSome then
    throw (IO.userError "array declaration initialized a different binding")
  -- A prior effect may have changed the contents of the slot.
  let .ok () done := Machine.runUnits 32 pre (start.assign b (.num 7))
    | throw (IO.userError "array declarations stopped")
  let some ⟨some (.obj _), false⟩ := done.cellAt a | throw (IO.userError "const not initialized")
  let some ⟨some (.obj _), true⟩ := done.cellAt b | throw (IO.userError "let not overwritten")
  let some ⟨some (.obj _), true⟩ := done.cellAt d | throw (IO.userError "var not written")
  let .fuel := Machine.runUnits 2 [seed] start | throw (IO.userError "unexpected array completion")
  -- In this machine initVar can succeed without inserting a missing slot.
  let .ok () missing := Machine.runUnits 32 [seed] {start with cells := #[]}
    | throw (IO.userError "missing-slot control failed")
  unless (missing.cellAt a).isNone do
    throw (IO.userError "missing-slot control created a binding")

  let fn (last : Stmt) := Expr.func (.mk (.fixed "change") .normal true []
    [.expr (.assign (.var "side") (.num 7)), last])
  let calls := Program.single [
    .decl .var "side" (.num 0),
    .decl .const "change" (fn (.ret (.num 42))),
    .decl .const "alias" (.var "change"),
    .decl .const "answer" (.call (.var "alias") [])]
  let .ok linked ready := link calls (initialState World.probe calls.regions [])
    | throw (IO.userError "failed to link call")
  let [side, change, alias, answer] := unitsOf linked | throw (IO.userError "missing call units")
  let some target := answer.env.vars.lookup "answer" | throw (IO.userError "missing answer")
  let some changed := answer.env.vars.lookup "side" | throw (IO.userError "missing side effect")
  let pre := [side, change, alias]
  if (MachineWritable.check target pre (.bound false false)).isSome then
    throw (IO.userError "aliased callee initialized the result before the call")
  let some ⟨false, _⟩ := MachineWritable.check target (pre ++ [answer]) (.bound false false)
    | throw (IO.userError "lost initialization by a call through an alias")
  let .ok () before := Machine.runUnits 64 pre ready | throw (IO.userError "call setup failed")
  let .ok () after := Machine.runUnits 64 [answer] before | throw (IO.userError "call failed")
  unless after.cellAt target == some ⟨some (.num 42), false⟩ &&
      after.cellAt changed == some ⟨some (.num 7), true⟩ do
    throw (IO.userError "lost declaration store or callee effect")
  let init (e : Expr) : LinkedUnit := (answer.id, .decl .const "answer" e, answer.env)
  let .throw (.num 8) abrupt := Machine.runUnits 64 [init (.call (fn (.throw (.num 8))) [])] before
    | throw (IO.userError "throwing initializer returned")
  unless abrupt.cellAt target == some ⟨none, false⟩ &&
      abrupt.cellAt changed == some ⟨some (.num 7), true⟩ do
    throw (IO.userError "throw lost the effect or ran the store")
  let pause := init (.prim .awaitValue [.num 1])
  let .ok (.paused _ [.declStmt _ .const "answer"]) pending :=
      Machine.run 64 (.stmt pause.env pause.stmt, []) before
    | throw (IO.userError "await did not save the declaration")
  unless pending.cellAt target == some ⟨none, false⟩ do
    throw (IO.userError "await initialized the binding before resumption")
  let .unknown _ _ := Machine.runUnits 64 [pause] before
    | throw (IO.userError "a paused activation passed the flow check")

  let assign (rhs : Expr) : LinkedUnit :=
    (answer.id, .expr (.assign (.var "side") rhs), answer.env)
  let .throw (.num 8) failed :=
      Machine.runUnits 64 [assign (.call (fn (.throw (.num 8))) [])] before
    | throw (IO.userError "assignment swallowed a throw")
  unless failed.cellAt changed == some ⟨some (.num 7), true⟩ do
    throw (IO.userError "lost the write preceding the throw")
  let .unknown _ paused := Machine.runUnits 64 [assign (.prim .awaitValue [.num 1])] before
    | throw (IO.userError "assignment completed during suspension")
  unless paused.cellAt changed == before.cellAt changed do
    throw (IO.userError "assigned before resumption")

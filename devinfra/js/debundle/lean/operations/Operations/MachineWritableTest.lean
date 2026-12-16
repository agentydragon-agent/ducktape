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

module

import Operations.CallableReceiver

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

/-- A named import called as a bare function. Observe the same live cell before and after. -/
private def readThenCall (lookup : Name → Option Addr) (name fn : Name) (fuel : Nat) :
    M w (Val × Val × Val) := do
  let some cell := lookup name | unknown "missing exported value"
  let some binding := lookup fn | unknown "missing exported function"
  let before ← readCell cell
  let callee ← readCell binding
  let result ← Machine.call fuel callee .undef []
  return (before, result, ← readCell cell)

/-- At the certified world and startup bound, one successful source observation
after the drain transfers to the reinstalled output. Call fuel is independent. -/
private theorem transfer {state : GraphState} {actual output w startupFuel}
    (files : state.CertifiedOutput actual output)
    (startup : StartupAt state.promises state.installed output state.startupDisplay w startupFuel)
    (src : CheckedLink state.installed w state.startupDisplay)
    (dst : CheckedLink output w state.startupDisplay)
    {owner : CoreJS.Module} (member : owner ∈ state.before.modules)
    {rows} (resolved : EntryExports.resolve owner.name src.linked = .ok rows)
    (unique : (rows.map Prod.fst).Nodup) (name fn : Name) (fuel : Nat) {values endState}
    (seen : (Machine.runProgram w state.startupDisplay startupFuel state.installed).bindM
      (fun _ => readThenCall (fun key => rows.lookup key) name fn fuel) = .ok values endState) :
    ∃ exported, EntryExports.resolve owner.name dst.linked = .ok exported ∧
      (Machine.runProgram w state.startupDisplay startupFuel output).bindM
        (fun _ => readThenCall (fun key => exported.lookup key) name fn fuel) = .ok values endState := by
  obtain rfl := files.target
  obtain ⟨exported, found, perm⟩ := state.preservesPublicExports src dst owner member rows resolved
  obtain ⟨_, left, right⟩ := startup.normal
  exact ⟨exported, found, by
    rwa [← left.trans right.symm, ← funext (EntryExports.lookup_eq_of_perm perm unique)]⟩

/-- The live and snapshot spellings of the same default export have the same
initial read and call result. Only a read in the returned state distinguishes them. -/
public def main : IO Unit := do
  for (clause, expected) in [("export {current as default};", 1), ("export default current;", 0)] do
    let text := "let current = 0; function advance() { return ++current; } export {advance, current}; " ++ clause
    let input ← IO.ofExcept (CallableReceiver.parse [("entry.mjs", text)])
    let graph ← IO.ofExcept (GraphState.init [] "entry.mjs" input)
    let some run := CallableReceiver.run? graph.installed [] 128 | throw (IO.userError "startup stopped")
    let rows ← IO.ofExcept (EntryExports.resolve "entry.mjs" run.modules)
    let .ok (before, result, after) _ := readThenCall (fun key => rows.lookup key) "default" "advance" 64 run.state
      | throw (IO.userError "call stopped")
    unless before == .num 0 && result == .num 1 && after == .num expected do
      throw (IO.userError "incorrect live read, return value or final read")

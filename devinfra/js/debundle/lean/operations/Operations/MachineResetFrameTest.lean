module

import Operations.MachineResetFrame
import EsmSplit.CoreJS.Reachability

open CoreJS EsmSplit.Approaches.Operations

/-- Both calls queue a reaction. Redirecting the write before
[Await](https://tc39.es/ecma262/#sec-await) adds a path to moved through
the hoisted function object without changing the call site. -/
private def exercise (writesMoved : Bool) : IO Unit := do
  let target := if writesMoved then "moved" else "live"
  let start := Func.mk (.fixed "start") .asyncFn false [] [
    .expr (.assign (.var target) (.num 9)), .expr (.prim .awaitValue [.num 2]), .ret (.num 42)]
  let p := Program.single [.decl .let_ "live" (.num 0), .funDecl start,
    .decl .const "result" (.call (.var "start") []), .decl .var "moved" .undef]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "async link failed")
  let [seed, _, call, reset] := unitsOf linked | throw (IO.userError "missing call or reset")
  let some c := reset.env.vars.lookup "moved" | throw (IO.userError "missing moved")
  let some live := seed.env.vars.lookup "live" | throw (IO.userError "missing live")
  let outside := fun node : HeapNode => node.addr.region != c.region
  let .isTrue before := (inferInstance : Decidable
    (ready.region = 0 ∧ ready.cellAt c = some ⟨some .undef, true⟩))
    | throw (IO.userError "reset was not initially redundant")
  let window := [seed, call]
  let .isTrue scope := (inferInstance : Decidable (window.all fun u => MachineScope.supported u.stmt))
    | throw (IO.userError "prefix or call lacks scope agreement")
  let .isTrue roots := (inferInstance : Decidable (window.all fun u =>
    u.id + 1 != c.region && (u.env.capture u.stmt.free).nodes.all outside))
    | throw (IO.userError "prefix or call site directly mentions moved")
  if closed : accessOk ready [] outside then
    if writesMoved then throw (IO.userError "missed the closure's capture of moved")
    match reached : Machine.runUnits 16 [seed] ready with
    | .ok () _ =>
      have _keep := fun (frames : ∀ n, Machine.RunFrame World.probe (fun _ => True)
          c.region (fun _ => False) (fun node => outside node) n) =>
        MachineResetFrame.afterPrefix (units := [call]) frames scope (by
          intro u hu
          have allowed := List.all_eq_true.mp roots u hu
          simp only [Bool.and_eq_true, bne_iff_ne, List.all_eq_true] at allowed
          exact ⟨⟨allowed.1, trivial⟩, allowed.2⟩)
          (accessOk_sound closed) before reached
      pure ()
    | _ => throw (IO.userError "prefix failed")
  else if !writesMoved then throw (IO.userError "unreferenced module binding blocked the call")
  let .ok () early := Machine.runUnits 128 [seed, reset, call] ready
    | throw (IO.userError "early reset failed")
  let .ok () late := Machine.runUnits 128 [seed, call, reset] ready
    | throw (IO.userError "late reset failed")
  unless early.jobs.size == 1 && late.jobs.size == 1 do throw (IO.userError "expected suspension")
  let expected := if writesMoved then Val.num 9 else .undef
  unless early.cellAt c == some ⟨some expected, true⟩ && late.cellAt c == some ⟨some .undef, true⟩ do
    throw (IO.userError "wrong binding after moving the reset")
  let visible := some (Binding.mk (some (.num (if writesMoved then 0 else 9))) true)
  unless early.cellAt live == visible && late.cellAt live == visible do
    throw (IO.userError "lost the visible write")

public def main : IO Unit := do
  exercise false
  exercise true

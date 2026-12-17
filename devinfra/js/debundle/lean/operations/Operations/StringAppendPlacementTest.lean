module

import Operations.StringAppendAudit
import Operations.Schedule
import Operations.StartupTransfer

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def exports := [("read", "read"), ("helper", "helper"), ("trace", "trace"), ("twin", "twin")]

private def graph (rows : List (Nat × Stmt)) : Program := ⟨"entry", [⟨"entry", [], rows, exports⟩]⟩

private def split (moved retained : List (Nat × Stmt)) : Program :=
  let names := [("read", "read"), ("helper", "helper")]
  ⟨"entry", [⟨"entry", [⟨"helpers", names⟩], retained, exports⟩, ⟨"helpers", [], moved, names⟩]⟩

public def main : IO Unit := do
  let reader := Expr.func (.mk (.fixed "") .arrow false [] [.ret (.var "helper")])
  let constant := Expr.func (.mk (.fixed "") .arrow false [] [.ret (.num 7)])
  let capture : Nat × Stmt := (0, .decl .const "read" reader)
  let seed : Nat × Stmt := (1, .decl .let_ "trace" (.str "start"))
  let append : Nat × Stmt := (2, .expr (.assignOp (.var "trace") .add (.str " end")))
  let helper : Nat × Stmt := (3, .decl .const "helper" constant)
  let twin : Nat × Stmt := (4, .decl .const "twin" constant)
  let p := graph [capture, seed, append, helper, twin]
  let q := split [capture, helper] [seed, append, twin]
  let pair ← IO.ofExcept (checkProbePair p q)
  let work := MachineFamily.prepare pair (OrderedMachine.scheduleRows pair)
  let plan := Thunk.mk fun _ => ExchangeScript.scriptFor work.rows.before.units work.rows.after.units
  -- This placement already received an unconditional machine plan at the
  -- production decision. Preserve that guarantee when selecting the new producer.
  let .ok (.exchanged _ _ _ (.machine _)) := checkLinkedMove [] pair true
    | throw (IO.userError "the projected capture lost its original machine plan")
  let some ⟨comparison⟩ := MachineStringAppendPlacement.check? pair.before.ready work.left work.right plan
    | throw (IO.userError "expected the checked append placement")
  let s := linkState World.probe [] pair.before.ready
  for n in [:9] do
    have _m := comparison.machine World.probe [] n
    have _a := comparison.runs World.probe [] n
    for units in [work.left, work.right] do
      match Machine.runUnits n units s with
      | .fuel => unless n < 8 do throw (IO.userError "machine exhausted at its threshold")
      | .ok () _ => unless n == 8 do throw (IO.userError "machine finished early")
      | _ => throw (IO.userError "unexpected machine result")
      match runUnits n units s with
      | .fuel => unless n < 3 do throw (IO.userError "audit exhausted at its threshold")
      | .ok () _ => unless n ≥ 3 do throw (IO.userError "audit finished early")
      | _ => throw (IO.userError "unexpected audit result")
  let changed := split [capture, helper] [seed, append, (twin.1, .decl .const "twin" (.num 7))]
  let changedPair ← IO.ofExcept (checkProbePair p changed)
  let changedWork := MachineFamily.prepare changedPair (OrderedMachine.scheduleRows changedPair)
  if changedWork.suffix.get.isOk then throw (IO.userError "accepted changed shared suffix")
  let check := MachineStringAppendPlacement.check? pair.before.ready work.left work.right
  if (check (Thunk.mk fun _ => some [0])).isSome then throw (IO.userError "accepted stale script")
  let [read, init, write, fn] := work.left | throw (IO.userError "missing displaced rows")
  let some cell := fn.env.vars.lookup "helper" | throw (IO.userError "missing control binding")
  let relink (vars : List (Name × Addr)) : LinkedUnit :=
    (write.id, write.stmt, {write.env with vars})
  let hit := fun altered => (MachineStringAppendPlacement.check? pair.before.ready
    [read, init, altered, fn] [read, fn, init, altered] plan).isSome
  if hit (relink (("trace", cell) :: write.env.vars)) then throw (IO.userError "accepted redirected append")
  if hit (relink []) then throw (IO.userError "accepted missing append binding")
  -- A saved script can also start from an already-initialized binding.
  -- Replacing that value invalidates the witness even if the address and
  -- both linked orders are unchanged.
  let .ok () reached := Machine.runUnits 8 [read, init] pair.before.ready
    | throw (IO.userError "setup did not initialize the string")
  let some addr := write.env.vars.lookup "trace" | throw (IO.userError "missing live binding")
  let replay := fun state => (MachineStringAppendPlacement.check? state [write, fn] [fn, write]
    (Thunk.mk fun _ => some [0])).isSome
  unless replay reached do throw (IO.userError "refused already-initialized text")
  if replay (reached.assign addr (.num 1)) then throw (IO.userError "reused a stale text binding")
  -- A hoisted var already contains undefined at link time. It must be
  -- writable when the initializer executes in either order.
  let hoisted : Nat × Stmt := (seed.1, .decl .var "trace" (.str "start"))
  let hoistedPair ← IO.ofExcept (checkProbePair (graph [capture, hoisted, append, helper, twin])
    (split [capture, helper] [hoisted, append, twin]))
  let hw := MachineFamily.prepare hoistedPair (OrderedMachine.scheduleRows hoistedPair)
  let hp := Thunk.mk fun _ => ExchangeScript.scriptFor hw.rows.before.units hw.rows.after.units
  let accepts := fun ready => (MachineStringAppendPlacement.check? ready hw.left hw.right hp).isSome
  unless accepts hoistedPair.before.ready do throw (IO.userError "refused a writable var initializer")
  let _ :: initVarRow :: _ := hw.left | throw (IO.userError "missing var initializer")
  let some varAddr := initVarRow.env.vars.lookup "trace" | throw (IO.userError "missing var binding")
  let ready := hoistedPair.before.ready
  let locked := {ready with cells := ready.cells.modify varAddr.region (·.modify varAddr.index fun b => {b with mutable := false})}
  if accepts locked then throw (IO.userError "accepted an immutable var initializer")
  let regex : Nat × Stmt := (helper.1, .decl .const "helper" (.regexp ⟨"tag", "g"⟩))
  let rp ← IO.ofExcept (checkProbePair (graph [capture, seed, append, regex, twin])
    (split [capture, regex] [seed, append, twin]))
  let .ok (.exchanged _ _ _ (.machine _)) := checkLinkedMove [] hoistedPair true
    | throw (IO.userError "the hoisted seed lost its original machine plan")
  let rwk := MachineFamily.prepare rp (OrderedMachine.scheduleRows rp)
  let proposal := Thunk.mk fun _ => ExchangeScript.scriptFor rwk.rows.before.units rwk.rows.after.units
  let checked ← IO.ofExcept (checkLinkedMove [] rp true)
  let .exchanged _ _ _ (.script ..) := checked | throw (IO.userError "RegExp startup lost its bounded script")
  let layout : CheckedSchedule [] _ _ := ⟨rp, checked.proof⟩
  if layout.checkedFor?.isSome then throw (IO.userError "treated bounded RegExp startup as unconditional")
  if (MachineStringAppendPlacement.check? rp.before.ready rwk.left rwk.right proposal).isSome then
    throw (IO.userError "startup producer admitted a RegExp pivot")
  for n in [0, 2, 24] do
    let bounded := scheduleBefore? [] (rp.before.forWorld World.probe []) (rp.after.forWorld World.probe []) n (some layout)
    unless bounded.isSome do throw (IO.userError s!"RegExp bounded script refused at {n+8}")
  let some ⟨cert⟩ := MachineStringAppendPlacement.checkAllocating? rp.before.ready rwk.left rwk.right proposal
    | throw (IO.userError "refused a linked RegExp allocation pivot")
  let [_, _, _, pivot] := rwk.left | throw (IO.userError "missing pivot")
  let some dest := pivot.env.vars.lookup "helper" | throw (IO.userError "missing RegExp binding")
  let start := linkState World.probe [] rp.before.ready
  for units in [rwk.left, rwk.right] do
    for n in [:10] do
      have _ := cert.machine World.probe [] n
      have _ := cert.runs World.probe [] n
      match Machine.runUnits n units start with
      | .fuel => unless n < 8 do throw (IO.userError "RegExp machine exceeded eight ticks")
      | .ok () last =>
        unless n ≥ 8 do throw (IO.userError "RegExp machine returned early")
        let some ⟨some (.obj obj), _⟩ := last.cellAt dest | throw (IO.userError "missing allocated object")
        unless (last.objAt obj).map (·.kind) == some (.regexp ⟨"tag", "g"⟩) do
          throw (IO.userError "wrong RegExp payload")
      | _ => throw (IO.userError "unexpected RegExp result")
      match runUnits n units start with
      | .fuel => unless n < 3 do throw (IO.userError "RegExp audit exceeded three ticks")
      | .ok () _ => unless n ≥ 3 do throw (IO.userError "RegExp audit returned early")
      | _ => throw (IO.userError "unexpected RegExp audit result")
  let [head, _, initRow, appRow] := rwk.right | throw (IO.userError "missing target pivot")
  let altered : LinkedUnit := (pivot.id, .decl .const "helper" (.regexp ⟨"tag", "i"⟩), pivot.env)
  if (MachineStringAppendPlacement.checkAllocating? rp.before.ready rwk.left [head, altered, initRow, appRow] proposal).isSome then
    throw (IO.userError "accepted changed RegExp flags at the projected position")

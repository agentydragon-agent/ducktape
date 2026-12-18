module

import Operations.ConstantCallPlacement
import EsmSplit.CoreJS.Eval

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

-- The projection visits only the true branch. Ordinary function entry scans both
-- branches for implicit arguments before the return expression can execute.
private def checkCallEntry : IO Unit := do
  for implicitArgs in [false, true] do
    let unused : Expr := if implicitArgs then .var "arguments" else .undef
    let body := Expr.cond (.bool true) (.num 1) unused
    let p := Program.single [.funDecl (.mk (.fixed "f") .normal false [] [.ret body] none)]
    let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link")
    let [u] := unitsOf linked | throw (IO.userError "missing declaration")
    let some summary := MachineProjection.intrinsic? [] ready u.env body | throw (IO.userError "missing body summary")
    unless summary.value == .num 1 && summary.cells.isEmpty do throw (IO.userError "unexpected return summary")
    let .ok callee _ := readVar u.env "f" ready | throw (IO.userError "missing callee")
    for invoke in [Machine.call 32, callFn 32] do
      let .ok value done := invoke callee .undef [] ready | throw (IO.userError "call failed")
      unless value == summary.value && done.objectCount == ready.objectCount + (if implicitArgs then 1 else 0) do
        throw (IO.userError "wrong call result or arguments allocation")

public def main : IO Unit := do
  checkCallEntry
  let p := Program.single [
    .funDecl (.mk (.fixed "make") .normal false [] [.ret (.num 1)] none),
    .decl .const "alias" (.var "make"),
    .decl .const "result" (.call (.var "alias") []),
    .decl .const "marker" (.bool false)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "missing constant-call link")
  let [_, copy, call, tag] := unitsOf linked | throw (IO.userError "missing saved-call rows")
  let some dst := call.env.vars.lookup "result" | throw (IO.userError "missing result destination")
  let some mark := tag.env.vars.lookup "marker" | throw (IO.userError "missing marker destination")
  -- The same call now writes into the marker cell; only its linked destination changed.
  let redirected : LinkedUnit := (call.id, call.stmt, {call.env with vars := ("result", mark) :: call.env.vars})
  for reverse in [false, true] do
    let before := fun u => if reverse then [copy, tag, u] else [copy, u, tag]
    let after := fun u => if reverse then [copy, u, tag] else [copy, tag, u]
    let some ⟨cert⟩ := ConstantCallPlacement.exchanged? ready (before call) (after call)
      | throw (IO.userError "lost a saved call after copying the callee")
    have _audit := cert.machine World.probe [] 11
    let .ok () final := Machine.runUnits 13 (after call) ready
      | throw (IO.userError "saved call did not complete")
    unless (final.cellAt dst).bind Binding.value == some (.num 1) &&
        (final.cellAt mark).bind Binding.value == some (.bool false) do
      throw (IO.userError "saved call or marker wrote the wrong value")
    if (ConstantCallPlacement.exchanged? ready (before redirected) (after redirected)).isSome then
      throw (IO.userError "accepted a saved call redirected into the marker cell")
  -- A live read is still unsafe when the call overwrites that very cell.
  let prior := ready.assign dst (.num 6)
  let peer : LinkedUnit := (tag.id, .decl .const "marker" (.var "seed"),
    {tag.env with vars := ("seed", dst) :: tag.env.vars})
  if (ConstantCallPlacement.exchanged? prior [copy, call, peer] [copy, peer, call]).isSome then
    throw (IO.userError "crossed a live alias of the call result")

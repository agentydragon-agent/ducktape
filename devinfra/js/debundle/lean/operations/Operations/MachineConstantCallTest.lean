module

import Operations.MachineReachedConstant

open CoreJS EsmSplit.Approaches.Operations

private def check (s : State World.probe) (u : LinkedUnit) (dest : Name) (expected : Float) : IO Unit := do
  let some plan := MachineConstantCall.check? s u | throw <| IO.userError "missing call budget"
  unless plan.threshold == 13 && (plan.prefixStep? 5).isSome && (plan.prefixStep? 4).isNone do
    throw <| IO.userError "wrong constant call threshold"
  let .fuel := Machine.runUnits 12 [u] s | throw <| IO.userError "call completed too early"
  let .ok () actual := Machine.runUnits 13 [u] s | throw <| IO.userError "call did not complete"
  for t in [actual, plan.next] do
    let .ok (.num value) _ := readVar u.env dest t | throw <| IO.userError "missing result"
    unless value == expected do throw <| IO.userError "stale callee"

public def main : IO Unit := do
  let fn := fun value => Expr.func (.mk (.fixed "f") .normal true [] [.ret (.num value)])
  let captured := Expr.func (.mk (.fixed "g") .normal true [] [.ret (.var "marker")])
  let p := Program.single [.decl .let_ "f" (fn 7), .decl .const "alias" (.var "f"),
    .expr (.assign (.var "f") (fn 9)), .decl .const "x" (.call (.var "alias") []),
    .decl .var "y" (.call (.var "f") []), .decl .const "g" captured,
    .decl .const "marker" (.str (.text "ready")), .decl .const "z" (.call (.var "g") [])]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "constant call link"
  let [seed, alias, write, saved, live, capture, marker, reads] := unitsOf linked
    | throw <| IO.userError "constant call schedule"
  if (MachineConstantCall.check? ready live).isSome then throw <| IO.userError "accepted uninitialized callee"
  let .ok () before := Machine.runUnits 32 [seed, alias] ready | throw <| IO.userError "seed"
  check before live "y" 7
  let .ok () after := Machine.runUnits 32 [write] before | throw <| IO.userError "rebind"
  check after live "y" 9
  check after saved "x" 7
  let fail : LinkedUnit := (live.id, .decl .var "alias" (.call (.var "f") []), live.env)
  let .throw _ _ := Machine.runUnits 13 [fail] after | throw <| IO.userError "expected immutable write"
  if (MachineConstantCall.check? after fail).isSome then throw <| IO.userError "accepted throwing write"
  -- Same cells and heap size, but a different [[Call]] slot at the saved address.
  let .ok (.obj address) _ := readVar saved.env "alias" after | throw <| IO.userError "alias"
  let .ok () changed := modifyObj address (fun o => {o with code := none}) after
    | throw <| IO.userError "replace function object"
  let .throw _ _ := Machine.runUnits 13 [saved] changed | throw <| IO.userError "expected non-callable"
  if (MachineConstantCall.check? changed saved).isSome then throw <| IO.userError "accepted stale object"
  let lookup : MachineExchange.Lookup (fun _ _ => True) := fun _ => none
  let some plan := MachineReachedConstant.check? after lookup saved marker
    | throw <| IO.userError "independent marker"
  unless plan.addr == address do throw <| IO.userError "wrong saved object"
  for dest in ["alias", "x"] do
    let conflict : LinkedUnit := (marker.id, .decl .const dest (.num 3), marker.env)
    if (MachineReachedConstant.check? after lookup saved conflict).isSome then
      throw <| IO.userError "accepted conflicting binding"
  let .ok () closure := Machine.runUnits 32 [capture] after | throw <| IO.userError "capture"
  let .throw _ _ := Machine.runUnits 32 [reads, marker] closure | throw <| IO.userError "expected TDZ"
  let .ok () _ := Machine.runUnits 32 [marker, reads] closure | throw <| IO.userError "marker read"
  if (MachineReachedConstant.check? closure lookup reads marker).isSome then
    throw <| IO.userError "accepted captured marker"

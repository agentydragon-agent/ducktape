module

import Operations.MachineConstantCall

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
  let p := Program.single [.decl .let_ "f" (fn 7), .decl .const "alias" (.var "f"),
    .expr (.assign (.var "f") (fn 9)), .decl .const "x" (.call (.var "alias") []),
    .decl .var "y" (.call (.var "f") [])]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "constant call link"
  let [seed, alias, write, saved, live] := unitsOf linked | throw <| IO.userError "constant call schedule"
  if (MachineConstantCall.check? ready live).isSome then throw <| IO.userError "accepted uninitialized callee"
  let .ok () before := Machine.runUnits 32 [seed, alias] ready | throw <| IO.userError "seed"
  check before live "y" 7
  let .ok () after := Machine.runUnits 32 [write] before | throw <| IO.userError "rebind"
  let some original := SharedPrefix.constant? before live.env "f" | throw <| IO.userError "original function"
  let some kept := SharedPrefix.constant? before saved.env "alias" | throw <| IO.userError "saved alias"
  let some updated := SharedPrefix.constant? after live.env "f" | throw <| IO.userError "updated function"
  unless kept.src != original.src && kept.fn == original.fn && updated.src == original.src &&
      updated.fn != original.fn do
    throw <| IO.userError "constant call confused the binding with its function object"
  let .ok (.obj retained) _ := readVar saved.env "alias" after | throw <| IO.userError "lost alias"
  unless retained == kept.fn do throw <| IO.userError "rebinding changed the saved function"
  check after live "y" 9
  check after saved "x" 7
  let fail : LinkedUnit := (live.id, .decl .var "alias" (.call (.var "f") []), live.env)
  let .throw _ _ := Machine.runUnits 13 [fail] after | throw <| IO.userError "expected immutable write"
  if (MachineConstantCall.check? after fail).isSome then throw <| IO.userError "accepted throwing write"

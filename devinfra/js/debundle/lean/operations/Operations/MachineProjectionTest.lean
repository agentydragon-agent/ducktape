module

import Operations.MachineExchange

open CoreJS EsmSplit.Approaches.Operations

private def promised : IO Unit := do
  let w := HostPremises.ecmascript.specialize World.probe
  have admitted : HostPromise.Worlds [.ecmascript] w := by
    intro p hp
    obtain rfl := List.mem_singleton.mp hp
    exact HostPremises.ecmascript.satisfied_specialize World.probe
  let p := Program.single [.decl .const "marker" (.num 1),
    .decl .var "saved" (.get (.prim (.globalRef "Object") []) (.str "defineProperty"))]
  let .ok linked s := link p (initialState w p.regions []) | throw (IO.userError "link capture")
  let us := unitsOf linked
  let accepts := fun contract n =>
    (MachineExchange.checkSchedule? us us.reverse n s (contract := contract)).isSome
  unless accepts (.admitted admitted) 40 do throw (IO.userError "promised capture")
  if accepts .empty 40 || accepts (.admitted admitted) 0 then
    throw (IO.userError "capture without evidence or without fuel")

private def fields : IO Unit := do
  let get := Expr.get (.var "alias") (.str "label")
  let p := Program.single [
    .decl .const "options" (.obj [.init (.str "label") (.num 1)]),
    .decl .const "alias" (.var "options"),
    .decl .const "spacing" (.num 3),
    .decl .const "label" get,
    .decl .const "threshold" (.binary .mul (.num 2) (.var "spacing"))]
  let .ok linked s := link p (initialState World.probe p.regions []) | throw (IO.userError "link fields")
  let [record, alias, spacing, label, threshold] := unitsOf linked | throw (IO.userError "field schedule")
  let pre := [record, alias, spacing]
  let accepts := fun prior peer =>
    (MachineExchange.checkSchedule? (prior ++ [label, peer]) (prior ++ [peer, label]) 64 s).isSome
  unless accepts pre threshold do throw (IO.userError "missing reached alias")
  if accepts [record, spacing] threshold then throw (IO.userError "accepted TDZ read")
  let write : LinkedUnit := (threshold.id,
    .expr (.assign (.member (.var "options") (.str "label")) (.num 4)), threshold.env)
  if accepts pre write then throw (IO.userError "crossed an aliased property write")
  let getter := Func.mk (.fixed "") .normal false [] [.throw (.num 5)]
  let abrupt : LinkedUnit := (record.id, .decl .const "options" (.obj [.getter (.str "label") getter]), record.env)
  if accepts [abrupt, alias, spacing] threshold then throw (IO.userError "projected throwing getter")

private def reachedTargets : IO Unit := do
  let tree := Expr.binary .mul (.binary .add (.num 1) (.num 2)) (.num 3)
  let field := Expr.get (.var "row") (.str "amount")
  let p := Program.single [
    .decl .const "row" (.obj [.init (.str "amount") (.num 9)]),
    .decl .var "out" tree,
    .decl .const "locked" (.num 0)]
  let .ok linked s := link p (initialState World.probe p.regions []) | throw (IO.userError "link targets")
  let [row, out, locked] := unitsOf linked | throw (IO.userError "target schedule")
  let .ok () t := Machine.runUnits 64 [row] s | throw (IO.userError "row prefix")
  let .ok () u := Machine.runUnits 64 [locked] t | throw (IO.userError "locked prefix")
  let rhs := fun x e => ((out.id, .decl .var x e, out.env) : LinkedUnit)
  -- Three literal steps, six operator steps and four declaration steps.
  unless (MachineExchange.effect? 5 t out).isSome && (MachineExchange.effect? 4 t out).isNone do
    throw (IO.userError "nested arithmetic fuel boundary")
  unless (MachineExchange.effect? 1 t (rhs "out" field)).isSome do
    throw (IO.userError "live projected destination")
  let comma := rhs "out" (.seq (.num 1) (.num 2))
  let some effect := MachineExchange.effect? 0 t comma
    | throw (IO.userError "closed comma initializer was not projected")
  unless effect.value == .num 2 do throw (IO.userError "wrong projected comma value")
  let .ok () commaState := Machine.runUnits 32 [comma] t
    | throw (IO.userError "projected comma initializer stopped")
  let .ok (.num 2) _ := readVar out.env "out" commaState
    | throw (IO.userError "projected comma initializer stored the wrong value")
  for e in [tree, field, Expr.var "row"] do
    for state in [t, u] do
      if (MachineExchange.effect? 40 state (rhs "locked" e)).isSome then
        throw (IO.userError "wrote an uninitialized or immutable binding")

public def main : IO Unit := do
  reachedTargets
  promised
  fields

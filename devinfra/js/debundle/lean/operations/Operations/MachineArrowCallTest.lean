module

import Operations.MachinePrefix

open CoreJS EsmSplit.Approaches.Operations

private def arrow (params : List Name) (e : Expr) : Expr :=
  .func (.mk (.fixed "") .arrow false params [.ret e])

public def main : IO Unit := do
  let getter := arrow [] (.var "current")
  let wrapper := arrow [] (.call (.var "current") [])
  let factory := arrow ["current"] wrapper
  let p := Program.single [
    .decl .let_ "current" (.num 3),
    .decl .const "read" (.call factory [getter]),
    .decl .var "saved" (.call (arrow ["fn"] (.var "fn")) [.var "read"]),
    .expr (.assign (.var "current") (.num 8))]
  let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link failed")
  let [seed, make, save, write] := unitsOf linked | throw (IO.userError "wrong schedule")
  let .ok () s := Machine.runUnits 8 [seed] ready | throw (IO.userError "seed failed")
  let some budget := MachinePrefix.unitBudget? s make | throw (IO.userError "reader refused")
  let .fuel := Machine.runUnits (budget.threshold - 1) [make] s | throw (IO.userError "finished early")
  let .ok () actual := Machine.runUnits budget.threshold [make] s | throw (IO.userError "reader exhausted")
  for state in [actual, budget.next] do
    let .ok (.obj a) _ := readVar make.env "read" state | throw (IO.userError "missing reader")
    let some obj := state.objAt a | throw (IO.userError "missing returned closure")
    let some (.data (.str name) ..) := obj.props.lookup (.str "name")
      | throw (IO.userError "missing function name")
    unless name == "" do throw (IO.userError "the declaration renamed a returned function")
    let some alias := MachinePrefix.unitBudget? state save | throw (IO.userError "identity refused")
    let .ok (.obj b) _ := readVar save.env "saved" alias.next | throw (IO.userError "missing alias")
    unless a == b && a.region == make.id+1 do throw (IO.userError "wrong closure identity")
    let .ok (.num before) t := Machine.call 64 (.obj b) .undef [] alias.next | throw (IO.userError "read failed")
    let .ok () u := Machine.runUnits 16 [write] t | throw (IO.userError "write failed")
    let .ok (.num after) _ := Machine.call 64 (.obj b) .undef [] u | throw (IO.userError "second read failed")
    unless before == 3 && after == 8 do throw (IO.userError "lost live binding")
  for e in [Expr.call factory [.var "read"], .call factory [.spreadArg getter],
            .call (arrow ["x"] (.assign (.var "current") (.num 7))) [getter]] do
    if (MachineArrowCall.check? s (make.id, .decl .const "read" e, make.env)).isSome then
      throw (IO.userError "accepted a TDZ read, spread or early write")

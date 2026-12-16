module

import Operations.MachinePrefix

open CoreJS EsmSplit.Approaches.Operations

private def ctor := Func.mk (.fixed "Inner") .classCtor false [] []

private def check (kind : DeclKind) (ms : List ClassMember) (cost : Nat) : IO Unit := do
  let p := Program.single [.decl kind "Outer" (.cls (.fixed "Inner") true ctor ms),
    .decl .const "marker" (.str "moved")]
  let .ok linked s := link p (initialState World.probe p.regions [])
    | throw (IO.userError "class link")
  let [u, marker] := unitsOf linked | throw (IO.userError "class schedule")
  let some step := MachinePrefix.unitBudget? s u | throw (IO.userError "class refused")
  unless step.threshold == cost do throw (IO.userError "incorrect class threshold")
  unless (MachinePrefix.checkBudget? s [u, marker] [marker, u]).isSome do
    throw (IO.userError "independent marker could not cross class")
  for n in [:cost] do
    let .fuel := Machine.runUnits n [u] s | throw (IO.userError "class completed early")
  let .ok () actual := Machine.runUnits cost [u] s | throw (IO.userError "class exhausted")
  for state in [actual, step.next] do
    let .ok (.obj c) _ := readVar u.env "Outer" state | throw (IO.userError "class binding")
    let some cls := state.objAt c | throw (IO.userError "missing constructor")
    let some (.data (.obj proto) false false false) := cls.props.lookup (.str "prototype")
      | throw (IO.userError "missing prototype")
    let some obj := state.objAt proto | throw (IO.userError "missing prototype object")
    let some (.data (.obj back) true false true) := obj.props.lookup (.str "constructor")
      | throw (IO.userError "missing constructor link")
    unless back == c && c.region == u.id+1 && state.region == 0 do
      throw (IO.userError "wrong constructor link or region")
    unless ms.isEmpty do
      let some (.data (.num n) true true true) := cls.props.lookup (.str "limit")
        | throw (IO.userError "missing static data")
      let some (.accessor (.obj _) .undef false true) := obj.props.lookup (.str "size")
        | throw (IO.userError "missing getter")
      let some (.data (.obj fn) true false true) := obj.props.lookup (.str "run")
        | throw (IO.userError "missing method")
      let some method := state.objAt fn | throw (IO.userError "missing function")
      let some (.closure _ captured []) := method.code | throw (IO.userError "missing closure")
      let .ok (.obj self) _ := readVar captured "Inner" state | throw (IO.userError "class name")
      unless n == 3 && self == c && captured.home == some proto do
        throw (IO.userError "wrong static value, self binding or method home")
  let base := Expr.cls (.fixed "Inner") true ctor
  for bad in [Expr.derived (.fixed "Inner") true (.var "marker") [] none,
      base [.field true (.str "limit") (.var "marker")], base [.staticBlock ctor],
      base [.field false (.var "marker") .null]] do
    if (MachinePrefix.unitBudget? s (u.id, .decl kind "Outer" bad, u.env)).isSome then
      throw (IO.userError "accepted unsupported class")

public def main : IO Unit := do
  check .var [] 6
  let getter := Func.mk (.fixed "get size") .method false [] [.ret (.num 1)]
  let method := Func.mk (.fixed "run") .method false [] [.ret (.var "Inner")]
  check .const [.field true (.str "limit") (.num 3), .getter false (.str "size") getter,
    .method false (.str "run") method] 18

module

import Operations.MachinePlainObject

open CoreJS EsmSplit.Approaches.Operations

private def check (kind : DeclKind) (ps : List PropDef) (cost : Nat) : IO Unit := do
  let p := Program.single [.decl kind "opts" (.obj ps)]
  let .ok linked s := link p (initialState World.probe p.regions [])
    | throw (IO.userError "object link")
  let [u] := unitsOf linked | throw (IO.userError "object schedule")
  let some step := MachinePlainObject.budget? s u | throw (IO.userError "object refused")
  unless step.threshold == cost do throw (IO.userError "incorrect object threshold")
  let .fuel := Machine.runUnits (cost-1) [u] s | throw (IO.userError "object completed early")
  let .ok () actual := Machine.runUnits cost [u] s | throw (IO.userError "object exhausted")
  for state in [actual, step.next] do
    let .ok (.obj a) _ := readVar u.env "opts" state | throw (IO.userError "object binding")
    let some obj := state.objAt a | throw (IO.userError "missing object")
    unless a.region == u.id+1 && state.region == 0 && obj.proto == some objectProto do
      throw (IO.userError "wrong allocation region or prototype")
    if ps.isEmpty then
      unless obj.props.isEmpty do throw (IO.userError "unexpected own property")
    else
      let [(.str "label", .data (.str value) true true true)] := obj.props
        | throw (IO.userError "wrong data descriptor or duplicate key")
      unless value == "short" do throw (IO.userError "last definition did not win")
  let getter := Func.mk (.fixed "") .normal false [] [.ret (.num 1)]
  for bad in [PropDef.proto .null, .init (.str "__proto__") .null, .getter (.str "label") getter,
      .spread (.var "opts"), .init (.str "label") (.var "opts")] do
    let unit : LinkedUnit := (u.id, .decl kind "opts" (.obj (ps ++ [bad])), u.env)
    if (MachinePlainObject.budget? s unit).isSome then
      throw (IO.userError "accepted unsupported definition")

public def main : IO Unit := do
  let label := PropDef.init (.str "label") (.str "short")
  check .let_ [] 6
  check .const [label] 12
  check .var [.init (.str "label") (.num 0), label] 18

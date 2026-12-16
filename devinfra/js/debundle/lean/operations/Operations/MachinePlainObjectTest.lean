module

import Operations.MachinePlainObject

open CoreJS EsmSplit.Approaches.Operations

private def check (kind : DeclKind) (ps : List PropDef) (cost : Nat)
    (inspect : State World.probe → Addr → Obj → IO Unit) : IO Unit := do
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
    inspect state a obj
  let getter := Func.mk (.fixed "") .normal false [] [.ret (.num 1)]
  for bad in [PropDef.proto .null, .init (.obj []) .null, .init (.var "missing") .null,
      .init (.call (.var "key") []) .null, .getter (.str "label") getter,
      .method (.str "label") getter, .spread (.var "opts"), .init (.str "label") (.var "missing"),
      .init (.str "flag") (.unary .not (.var "missing")),
      .init (.str "count") (.unary .pos (.str "1"))] do
    let nested := PropDef.init (.str "child") (.obj [bad])
    for extra in [[bad], [nested, .init (.str "child") .null]] do
      let unit : LinkedUnit := (u.id, .decl kind "opts" (.obj (ps ++ extra)), u.env)
      if (MachinePlainObject.budget? s unit).isSome then
        throw (IO.userError "accepted unsupported definition")

private def labeled (obj : Obj) : IO Unit := do
  let [(.str "label", .data (.str value) true true true)] := obj.props
    | throw (IO.userError "wrong data descriptor or duplicate key")
  unless value == "short" do throw (IO.userError "last definition did not win")

private def child (obj : Obj) (key : String) : IO Addr := do
  let some (.data (.obj a) true true true) := obj.props.lookup (.str key)
    | throw (IO.userError s!"missing child {key}")
  return a

public def main : IO Unit := do
  -- A var binding already holds undefined during its initializer.
  check .var [.init (.str "before") (.var "opts")] 12 fun _ _ obj => do
    let some (.data .undef ..) := obj.props.lookup (.str "before")
      | throw (IO.userError "wrong pre-initializer value")
  -- ToPropertyKey runs before creating each property. The converted Number
  -- replaces the earlier String key and a computed "__proto__" stays own.
  check .const [.init (.str "6") .null, .init (.binary .mul (.num 2) (.num 3)) (.str "six"),
      .init (.str "__proto__") .null] 28 fun _ _ obj => do
    let some (.data (.str name) true true true) := obj.props.lookup (.str "6")
      | throw (IO.userError "wrong computed descriptor")
    let some (.data .null true true true) := obj.props.lookup (.str "__proto__")
      | throw (IO.userError "lost computed own property")
    unless name == "six" && obj.props.length == 2 do throw (IO.userError "distinct numeric and string keys")
  -- Minified booleans still evaluate their operands before creating each own property.
  check .var [.init (.str "north") (.unary .not (.num 0)), .init (.str "label") (.str "mask"),
    .init (.str "south") (.unary .not (.num 1))] 28 fun _ _ obj => do
      let some (.data (.bool true) true true true) := obj.props.lookup (.str "north")
        | throw (IO.userError "wrong !0 property")
      let some (.data (.bool false) true true true) := obj.props.lookup (.str "south")
        | throw (IO.userError "wrong !1 property")
  -- The named expression shadows the outer opts and keeps its own name.
  let self := Func.mk (.fixed "opts") .normal true [] [.ret (.var "opts")]
  check .const [.init (.str "read") (.func self)] 12 fun state root obj => do
    let fn ← child obj "read"
    let some closure := state.objAt fn | throw (IO.userError "missing closure")
    let some (.data (.str name) ..) := closure.props.lookup (.str "name")
      | throw (IO.userError "missing function name")
    unless name == "opts" && (closure.props.lookup (.str "prototype")).isSome do
      throw (IO.userError "wrong name or missing prototype")
    let .ok (.obj result) _ := Machine.call 32 (.obj fn) .undef [] state
      | throw (IO.userError "self reference failed")
    unless result == fn && result != root do throw (IO.userError "lost self binding")
  -- The nested arrow closes over the outer binding before it is initialized.
  let arrow := Func.mk (.fixed "read") .arrow false [] [.ret (.var "opts")]
  check .let_ [.init (.str "child") (.obj [.init (.str "read") (.func arrow)])] 20 fun state root obj => do
    let some nested := state.objAt (← child obj "child") | throw (IO.userError "missing child")
    let fn ← child nested "read"
    let some closure := state.objAt fn | throw (IO.userError "missing arrow")
    let some (.closure _ closed []) := closure.code | throw (IO.userError "missing environment")
    let .ok (.obj result) _ := Machine.call 32 (.obj fn) .undef [] state
      | throw (IO.userError "capture failed")
    unless result == root && (closure.props.lookup (.str "prototype")).isNone do
      throw (IO.userError "wrong capture or arrow prototype")
    let .ok () changed := writeVar closed "opts" .null state | throw (IO.userError "mutation failed")
    let .ok .null _ := Machine.call 32 (.obj fn) .undef [] changed | throw (IO.userError "stale capture")
  let label := PropDef.init (.str "label") (.str "short")
  check .let_ [] 6 fun _ _ obj => do
    unless obj.props.isEmpty do throw (IO.userError "unexpected own property")
  check .const [label] 12 fun _ _ => labeled
  check .var [.init (.str "label") (.num 0), label] 18 fun _ _ => labeled
  check .const [.init (.str "left") (.obj [label]),
    .init (.str "right") (.obj [.init (.str "inner") (.obj [label])]),
    .init (.str "left") (.obj [])] 50 fun state root obj => do
      let atIndex := fun i => {root with index := root.index + i}
      let left ← child obj "left"
      let right ← child obj "right"
      let some parent := state.objAt right | throw (IO.userError "lost parent")
      let inner ← child parent "inner"
      unless right == atIndex 2 && inner == atIndex 3 && left == atIndex 4 do
        throw (IO.userError "wrong nested allocation order")
      let some empty := state.objAt left | throw (IO.userError "lost replacement")
      unless empty.props.isEmpty do throw (IO.userError "replacement inherited old fields")
      for addr in [atIndex 1, inner] do
        let some leaf := state.objAt addr | throw (IO.userError "lost nested allocation")
        labeled leaf

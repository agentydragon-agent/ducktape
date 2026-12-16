module

import Operations.MachineFamily

public section

open CoreJS EsmSplit EsmSplit.Approaches.Operations

private def checkBudget (s : State World.probe) (us : List LinkedUnit) (fuel : Nat) : IO Unit := do
  let some plan := MachinePrefix.prefixBudget? s us | throw <| IO.userError "missing prefix budget"
  unless plan.threshold == fuel do
    throw <| IO.userError s!"expected fuel {fuel}, got {plan.threshold}"
  let .ok () _ := Machine.runUnits fuel us s | throw <| IO.userError "prefix failed at threshold"
  if fuel > 0 then
    let .fuel := Machine.runUnits (fuel-1) us s | throw <| IO.userError "prefix finished too early"

private def checkArray (s : State World.probe) (u : LinkedUnit) (fuel : Nat) : IO Unit := do
  let some plan := MachineDenseSpread.arrayBudget? s u | throw <| IO.userError "missing array budget"
  unless plan.threshold == fuel do
    throw <| IO.userError s!"expected {fuel} array ticks, got {plan.threshold}"
  let .fuel := Machine.runUnits (fuel-1) [u] s | throw <| IO.userError "array finished too early"
  let .ok () _ := Machine.runUnits fuel [u] s | throw <| IO.userError "array failed at threshold"

private def denseSpreads : IO Unit := do
  let table := fun (name : String) (xs : List Expr) => Stmt.decl .const name (.arr xs)
  let spread := fun name => Expr.spreadArg (.var name)
  let retained := Stmt.expr (.arr [.str "retained"])
  let multi := Program.single [
    table "video" [.str "mp4", .str "webm"], table "image" [.str "png", .str "jpeg"],
    table "search" [.str "name:", .str "path:"], .decl .const "marker" (.str ":"),
    .decl .const "version" (.num 7), retained, table "formats" [spread "video", spread "image"],
    table "prefixes" [.str "date:", spread "search"]]
  let .ok linked ready := link multi (initialState World.probe multi.regions [])
    | throw <| IO.userError "table link"
  let us := unitsOf linked
  let [a, b, c, marker, version, keep, formats, keys] := us | throw <| IO.userError "table units"
  let vs := [a, b, c, formats, keys, marker, version, keep]
  let .ok _ := SuspendExchange.checkPrefix ready 32 us vs | throw <| IO.userError "table exchange"
  let some _ := MachinePrefix.checkBudget? ready us vs
    | throw <| IO.userError "two table exchanges at low fuel"
  if (MachinePrefix.checkBudget? ready [a] [b]).isSome then
    throw <| IO.userError "equal budgets but different initialized cells"
  checkBudget ready us 14
  checkBudget ready vs 14
  checkArray ready keep 10
  let some _ := MachinePrefix.prefixStep? ready 2 keep
    | throw <| IO.userError "array step at exact threshold"
  if (MachinePrefix.prefixStep? ready 1 keep).isSome then
    throw <| IO.userError "accepted a short array step"
  for proto in [arrayProto, arrayIteratorProto] do
    let .ok () changed := modifyObj proto (fun o => {o with props := []}) ready
      | throw <| IO.userError "iterator change"
    if (MachinePrefix.prefixBudget? changed us).isSome || (SuspendExchange.checkPrefix changed 32 us vs).isOk then
      throw <| IO.userError "accepted a missing iterator or next method"
  let .ok () live := Machine.runUnits 40 [a,b,c] ready | throw <| IO.userError "table setup"
  let some addr := a.env.vars.lookup "video" | throw <| IO.userError "missing source cell"
  let some (.obj source) := (live.cellAt addr).bind Binding.value | throw <| IO.userError "missing source"
  for key in [arrayIteratorKey, PropertyKey.str "0"] do
    let .ok () changed := modifyObj source (fun o =>
      {o with props := (key, .data .undef true true true) :: o.props}) live
      | throw <| IO.userError "source change"
    if (MachinePrefix.prefixBudget? changed [formats]).isSome ||
        (SuspendExchange.checkPrefix changed 32 [keep, formats] [formats, keep]).isOk then
      throw <| IO.userError "accepted a shadowed iterator or non-string element"
  for size in [0, 10] do
    let strings := fun n => List.replicate n (Expr.str "entry")
    let p := Program.single [table "a" (strings (size / 2)), table "b" (strings size), retained,
      table "copy" (if size == 0 then [spread "a"] else [spread "a", spread "b"])]
    let .ok linked ready := link p (initialState World.probe p.regions [])
      | throw <| IO.userError "spread link"
    let [x,y,z,copy] := unitsOf linked | throw <| IO.userError "spread units"
    -- Measure the consumer separately: constructing b would dominate
    -- the second iterator's budget (ten strings after one earlier spread).
    let .ok () live := Machine.runUnits 48 [x,y] ready | throw <| IO.userError "spread setup"
    checkArray ready x (if size == 0 then 6 else 26)
    checkArray live copy (if size == 0 then 10 else 19)
    let sources := if size == 0 then [x] else [x,y]
    let before := sources ++ [z,copy]
    let after := sources ++ [copy,z]
    checkBudget ready before (if size == 0 then 10 else 46)
    let some _ := MachinePrefix.checkBudget? ready before after
      | throw <| IO.userError "exchange across discarded array at low fuel"
    -- The same result from a flattened literal requires a different budget.
    let flat : LinkedUnit := (copy.id, table "copy" (strings (size / 2 + size)), copy.env)
    if (MachinePrefix.checkBudget? live [copy] [flat]).isSome then
      throw <| IO.userError "unequal thresholds"
    let .ok _ := SuspendExchange.checkPrefix ready 40 [x,y,z,copy] [x,y,copy,z]
      | throw <| IO.userError "empty or unequal spread exchange"
    if (SuspendExchange.checkPrefix ready 0 [x,y,z,copy] [x,y,copy,z]).isOk then
      throw <| IO.userError "accepted an exhausted spread prefix"

private def arrayStores : IO Unit := do
  let first := Func.mk (.fixed "first") .arrow false [] [.ret (.call (.var "second") [])]
  let second := Func.mk (.fixed "second") .arrow false [] [.ret (.str "v")]
  let p := Program.single [.decl .var "first" (.func first), .decl .var "middle" (.arr [.num 1]),
    .decl .var "second" (.func second), .decl .let_ "later" (.arr []), .decl .const "fixed" (.num 0)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "array store link"
  let [a, middle, b, later, fixed] := unitsOf linked | throw <| IO.userError "array store units"
  checkArray ready middle 10
  checkArray ready later 6
  let array (xs : List Expr) : LinkedUnit := (middle.id, .decl .var "middle" (.arr xs), middle.env)
  let heading := array [.num 0, .unary .neg (.num 1)]
  let flags := array [.unary .not (.num 0), .unary .not (.num 1)]
  for (u, fuel) in [(heading, 16), (flags, 18)] do
    checkArray ready u fuel
    for (us, vs) in [([a, u], [u, a]), ([u, a], [a, u])] do
      let some _ := MachinePrefix.checkBudget? ready us vs
        | throw <| IO.userError "moving a unary array past a closure"
  for arg in [Expr.unary .neg (.str "1"), .unary .not (.call (.var "first") [])] do
    if (MachineDenseSpread.arrayBudget? ready (array [arg])).isSome then
      throw <| IO.userError "accepted a conversion or skipped a call in an array element"
  let some _ := MachinePrefix.checkBudget? ready [a, middle, b] [a, b, middle]
    | throw <| IO.userError "gathering closures past a var array"
  let .ok () live := Machine.runUnits 10 [later, fixed] ready | throw <| IO.userError "binding setup"
  let write (u : LinkedUnit) (x : CoreJS.Name) : LinkedUnit := (u.id, .decl .var x (.arr [.num 2]), u.env)
  checkArray live (write later "later") 10
  for (s, bad) in [(ready, write later "later"), (live, write fixed "fixed")] do
    let .throw _ _ := Machine.runUnits 10 [bad] s | throw <| IO.userError "expected abrupt array write"
    if (MachineDenseSpread.arrayBudget? s bad).isSome then
      throw <| IO.userError "accepted an uninitialized or immutable destination"

private def elisions : IO Unit := do
  let items := [Expr.undef, .num 1, .undef]
  let sparse := Expr.prim (.sparseArray [0, 2]) items
  let p := Program.single [.decl .let_ "seed" (.num 1), .decl .var "a" sparse,
    .decl .const "b" (.prim (.sparseArray [0]) [.undef]), .decl .const "alias" (.var "a")]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "elision link"
  let [seed, a, b, alias] := unitsOf linked | throw <| IO.userError "elision units"
  checkBudget ready [seed, a, b, alias] 18
  checkArray ready b 10
  let some _ := MachinePrefix.checkBudget? ready [seed, a, b, alias] [seed, b, a, alias]
    | throw <| IO.userError "independent arrays with elisions"
  let dense : LinkedUnit := (a.id, .decl .var "a" (.arr items), a.env)
  if (MachinePrefix.checkBudget? ready [a] [dense]).isSome then
    throw <| IO.userError "treated holes as own undefined properties"
  let early : LinkedUnit := (a.id, .decl .var "a" (.prim (.sparseArray [0]) [.undef, .var "seed"]), a.env)
  if (MachinePrefix.prefixBudget? ready [early]).isSome then
    throw <| IO.userError "skipped a read before lexical initialization"

private def indexedRead : IO Unit := do
  let p := Program.single [.decl .const "a" (.arr [.num 40]), .decl .const "alias" (.var "a"),
    .decl .const "x" (.get (.var "a") (.num 0)),
    .expr (.assign (.member (.var "alias") (.num 0)) (.num 42))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "index link"
  let [a, alias, x, write] := unitsOf linked | throw <| IO.userError "index units"
  let accepts (s : State World.probe) := (MachinePrefix.unitBudget? s x).isSome
  if accepts ready then throw <| IO.userError "array read before initialization"
  let .ok () live := Machine.runUnits 10 [a, alias] ready | throw <| IO.userError "index setup"
  checkBudget live [x] 8
  let named : LinkedUnit := (x.id, .decl .const "x" (.get (.var "alias") (.str "0")), x.env)
  let some _ := MachinePrefix.checkBudget? ready [a, alias, x] [a, alias, named]
    | throw <| IO.userError "numeric and string keys through an alias"
  let .ok () changed := Machine.runUnits 32 [write] live | throw <| IO.userError "alias write"
  let some result := MachinePrefix.unitBudget? changed x | throw <| IO.userError "updated index"
  let .ok (.num value) _ := readVar x.env "x" result.next | throw <| IO.userError "index value"
  unless value == 42 do throw <| IO.userError "stale element after alias write"
  let .ok (.obj addr) _ := readVar a.env "a" live | throw <| IO.userError "array address"
  let hole := sparseArrayObject [0] [.undef]
  let .ok () inherited := modifyObj arrayProto (fun o =>
    {o with props := ("0", .data (.num 40) true true true) :: o.props}) live
    | throw <| IO.userError "prototype setup"
  for (s, obj) in [(live, hole), (inherited, hole),
      (live, {hole with props := [("0", .accessor (.host "getter") .undef true true)]}),
      (live, {(arrayObject [.num 40]) with kind := .proxy ⟨arrayProto, objectProto, false⟩})] do
    let .ok () unsafeRead := modifyObj addr (fun _ => obj) s | throw <| IO.userError "descriptor setup"
    if accepts unsafeRead then throw <| IO.userError "accepted hole, inherited data, accessor or proxy"

private def literalAssignment : IO Unit := do
  let make := Expr.func (.mk (.fixed "make") .normal true [] [.ret (.num 1)])
  let p := Program.single [.decl .const "make" make, .decl .let_ "count" (.num 0),
    .expr (.assign (.var "count") (.num 2)), .decl .const "retained" (.call (.var "make") []),
    .decl .const "moved" (.str "marker"), .decl .const "copy" (.var "count")]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "assignment link"
  let [fn, seed, write, call, marker, copy] := unitsOf linked | throw <| IO.userError "assignment units"
  checkBudget ready [seed, write] 8
  let some _ := MachinePrefix.checkBudget? ready [fn, seed, write, call, marker] [fn, seed, write, marker, call]
    | throw <| IO.userError "constant call exchange after assignment"
  if (MachinePrefix.checkBudget? ready [seed, write, copy] [seed, copy, write]).isSome then
    throw <| IO.userError "moved read across assignment"
  let .ok () live := Machine.runUnits 8 [seed, marker] ready | throw <| IO.userError "shadow setup"
  let some slot := write.env.vars.lookup "moved" | throw <| IO.userError "immutable slot"
  let shadow : LinkedUnit := (write.id, write.stmt, {write.env with vars := ("count", slot) :: write.env.vars})
  for (s, u) in [(ready, write), (live, shadow)] do
    let .throw _ _ := Machine.runUnits 8 [u] s | throw <| IO.userError "expected abrupt assignment"
    if (MachinePrefix.unitBudget? s u).isSome then
      throw <| IO.userError "assignment through TDZ or immutable shadow"

private def allocatingElements : IO Unit := do
  let read := Expr.func (.mk (.fixed "") .arrow false [] [.ret (.var "saved")])
  let sum := Expr.binary .add (.num 1) (.num 2)
  let p := Program.single [.decl .const "values" (.arr [read, read, sum]),
    .decl .var "saved" StableIntrinsic.standardMathPI.readExpr]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "array capture link"
  let [values, saved] := unitsOf linked | throw <| IO.userError "array capture units"
  let swap := fun ps u => (MachinePrefix.compare? (MachinePrefix.admitted ps)
    ready [u, saved] [saved, u]).isSome
  unless swap [.ecmascript] values && !swap [] values do
    throw <| IO.userError "array exchange must use the stable read promise"
  let array := fun es => ((values.id, .decl .const "values" (.arr es), values.env) : LinkedUnit)
  let one := Expr.func (.mk (.fixed "") .arrow false [] [.ret (.num 1)])
  for es in [[one], [sum], [.num 1], [.obj [.init (.str "a") (.arr [read])]]] do
    unless swap [.ecmascript] (array es) do throw <| IO.userError "ordinary array element refused"
  -- An immediate read would store undefined in the original order.
  if swap [.ecmascript] (array [.var "saved", read, sum]) then
    throw <| IO.userError "confused a captured cell with its value"
  checkBudget ready [values] 22
  let .ok () built := Machine.runUnits 22 [values] ready | throw <| IO.userError "array allocation"
  let .ok (.obj addr) _ := readVar values.env "values" built | throw <| IO.userError "array result"
  let some obj := built.objAt addr | throw <| IO.userError "missing array"
  let some (.data (.obj a) true true true) := obj.props.lookup (.str "0")
    | throw <| IO.userError "first closure"
  let some (.data (.obj b) true true true) := obj.props.lookup (.str "1")
    | throw <| IO.userError "second closure"
  unless {a with index := a.index+1} == b && {b with index := b.index+1} == addr &&
      obj.props.lookup (.str "2") == some (.data (.num 3) true true true) do
    throw <| IO.userError "element order or arithmetic"
  let .ok () changed := writeVar saved.env "saved" .null built | throw <| IO.userError "write to captured cell"
  for fn in [a, b] do
    let .ok .undef _ := Machine.call 32 (.obj fn) .undef [] built | throw <| IO.userError "initial capture"
    let .ok .null _ := Machine.call 32 (.obj fn) .undef [] changed | throw <| IO.userError "stale capture"
  let early := array [read, .var "values"]
  let .throw _ _ := Machine.runUnits 32 [early] ready | throw <| IO.userError "expected uninitialized read"
  for bad in [early, array [read, .spreadArg (.arr [])], array [.call read []]] do
    if (MachinePlainObject.budget? ready bad).isSome then
      throw <| IO.userError "accepted abrupt read, spread or call as an ordinary element"

private def lexicalArrayElements : IO Unit := do
  let p := Program.single [
    .decl .const "seed" (.num 7),
    .decl .const "values" (.arr [.var "seed", .num 4]),
    .decl .const "offset" (.num 2)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "lexical array link"
  let [seed, values, offset] := unitsOf linked | throw <| IO.userError "lexical array units"
  if (MachineDenseSpread.arrayBudget? ready values).isSome then
    throw <| IO.userError "accepted a lexical array element in its temporal dead zone"
  if (MachinePrefix.checkBudget? ready [seed, values] [values, seed]).isSome then
    throw <| IO.userError "moved a lexical array read ahead of its supplier"
  let .ok () live := Machine.runUnits 4 [seed] ready
    | throw <| IO.userError "lexical array supplier setup"
  checkArray live values 14
  let .ok () built := Machine.runUnits 14 [values] live
    | throw <| IO.userError "lexical array execution"
  let some cell := values.env.vars.lookup "values" | throw <| IO.userError "missing array binding"
  let some (.obj address) := (built.cellAt cell).bind Binding.value
    | throw <| IO.userError "missing lexical array result"
  let some object := built.objAt address | throw <| IO.userError "missing lexical array object"
  let some (.data (.num first) true true true) := object.props.lookup (.str "0")
    | throw <| IO.userError "missing first lexical array element"
  let some (.data (.num second) true true true) := object.props.lookup (.str "1")
    | throw <| IO.userError "missing second lexical array element"
  unless first == 7 && second == 4 do
    throw <| IO.userError "lexical array element values"
  let some _ := MachinePrefix.checkBudget? live [values, offset] [offset, values]
    | throw <| IO.userError "lexical array read across an independent scalar"

  let self := Program.single [.decl .var "self" (.arr [.var "self"])]
  let .ok selfLinked selfReady := link self (initialState World.probe self.regions [])
    | throw <| IO.userError "peer array link"
  let [selfArray] := unitsOf selfLinked | throw <| IO.userError "peer array units"
  let some selfCell := selfArray.env.vars.lookup "self" | throw <| IO.userError "missing peer binding"
  match selfReady.cellAt selfCell with
  | some ⟨some _, true⟩ => pure ()
  | _ => throw <| IO.userError "peer fixture binding is not live"
  if (MachineDenseSpread.arrayBudget? selfReady selfArray).isSome then
    throw <| IO.userError "accepted a lexical array read from the peer region"

private def compoundAssignment : IO Unit := do
  let append (suffix : String) := Stmt.expr (.assignOp (.var "trace") .add (.str suffix))
  let reader := Expr.func (.mk (.fixed "read") .arrow false [] [.ret (.var "trace")])
  let p := Program.single [.decl .let_ "trace" (.str "start"), append " middle",
    .decl .const "read" reader, .decl .const "copy" (.var "trace"), append " end",
    .decl .var "n" (.num 3), .expr (.assignOp (.var "n") .mul (.num 4))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "compound assignment link"
  let [seed, mid, fn, copy, last, num, mul] := unitsOf linked | throw <| IO.userError "compound units"
  let us := [seed, mid, fn, copy, last]
  checkBudget ready us 8
  let some _ := MachinePrefix.checkBudget? ready us [seed, fn, mid, copy, last]
    | throw <| IO.userError "deferred read crossed append"
  for changed in [[seed, copy, fn, mid, last], [seed, last, fn, copy, mid]] do
    if (MachinePrefix.checkBudget? ready us changed).isSome then
      throw <| IO.userError "reordered dependent appends or eager read"
  let some plan := MachinePrefix.prefixBudget? ready us | throw <| IO.userError "append budget"
  let .ok (.str trace) _ := readVar seed.env "trace" plan.next | throw <| IO.userError "missing trace"
  unless trace == "start middle end" do throw <| IO.userError "stale append"
  let .throw _ _ := Machine.runUnits 8 [mid] ready | throw <| IO.userError "expected TDZ throw"
  if (MachinePrefix.unitBudget? ready mid).isSome then throw <| IO.userError "append before initialization"
  checkBudget ready [num, mul] 8
  let mixed : LinkedUnit := (mid.id, .expr (.assignOp (.var "n") .add (.str " end")), mid.env)
  if (MachinePrefix.prefixBudget? ready [num, mixed]).isSome then
    throw <| IO.userError "treated a numeric binding as a string"

private def memberInitializer : IO Unit := do
  let fn := Expr.func (.mk (.fixed "read") .arrow false [] [.ret (.num 7)])
  let wrap (e : Expr) := Expr.get (.obj [.init (.str "read") e]) (.str "read")
  let p := Program.single [.decl .const "read" fn, .decl .const "marker" (.num 1),
    .decl .const "saved" (wrap (.var "read")), .decl .const "again" (wrap (wrap (.var "read")))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "member initializer link"
  let [read, marker, saved, again] := unitsOf linked | throw <| IO.userError "member initializer units"
  checkBudget ready [read, saved] 16
  checkBudget ready [read, again] 28
  let some plan := MachinePrefix.prefixBudget? ready [read, saved] | throw <| IO.userError "saved budget"
  let .ok (.obj original) _ := readVar read.env "read" plan.next | throw <| IO.userError "original reader"
  let .ok (.obj alias) _ := readVar saved.env "saved" plan.next | throw <| IO.userError "saved reader"
  unless original == alias do throw <| IO.userError "changed reader identity"
  let some row := plan.next.heap[saved.id+1]? | throw <| IO.userError "temporary object region"
  unless row.size == 1 do throw <| IO.userError "lost or duplicated receiver allocation"
  let some _ := MachinePrefix.checkBudget? ready [read, marker, saved] [read, saved, marker]
    | throw <| IO.userError "moving saved reader across marker"
  if (MachinePrefix.prefixBudget? ready [saved, read]).isSome then
    throw <| IO.userError "object shorthand read before initialization"
  let getter := Func.mk (.fixed "read") .normal false [] [.throw (.num 1)]
  let access := Expr.get (.obj [.getter (.str "read") getter]) (.str "read")
  let bad : LinkedUnit := (saved.id, .decl .const "saved" access, saved.env)
  if (MachinePrefix.unitBudget? ready bad).isSome then
    throw <| IO.userError "ignored a throwing getter on a temporary"

private def declarations : IO Unit := do
  let f := Func.mk (.fixed "self") .normal true [] [.ret (.var "live")]
  let p := Program.single [.decl .let_ "live" (.num 7), .decl .var "copy" (.var "live"),
    .decl .const "reader" (.func f), .decl .var "liveVar" (.num 9)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "declaration link"
  let [seed, copy, reader, marker] := unitsOf linked | throw <| IO.userError "declaration units"
  let us := [seed, copy, reader, marker]
  checkBudget ready us 4
  let some _ := MachinePrefix.checkBudget? ready us [reader, marker, seed, copy]
    | throw <| IO.userError "captured binding and live var alias"
  let write : LinkedUnit := (marker.id, .decl .var "live" (.num 9), marker.env)
  checkBudget ready [seed, write, copy] 4
  if (MachinePrefix.checkBudget? ready [seed, write, copy] [seed, copy, write]).isSome then
    throw <| IO.userError "alias crossed a write to its source"
  if (MachinePrefix.prefixBudget? ready [write, seed]).isSome then
    throw <| IO.userError "accepted an abrupt write to an uninitialized binding"

def main : IO Unit := do
  memberInitializer
  denseSpreads
  arrayStores
  elisions
  indexedRead
  literalAssignment
  lexicalArrayElements
  allocatingElements
  compoundAssignment
  declarations
  let p := Program.single [.decl .const "seed" (.num 7), .decl .const "alias" (.var "seed"),
    .decl .const "marker" (.num 2)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw <| IO.userError "prefix link"
  let [seed, alias, marker] := unitsOf linked | throw <| IO.userError "prefix schedule"
  let us := [seed, alias, marker]
  let vs := [seed, marker, alias]
  checkBudget ready [] 0
  checkBudget ready us 4
  let some _ := MachinePrefix.checkBudget? ready us vs
    | throw <| IO.userError "exact alias budgets below eight"
  if (MachinePrefix.prefixBudget? ready [alias, seed]).isSome then
    throw <| IO.userError "budget through temporal dead zone"
  if (MachineExchange.checkStatic? us vs).isSome then
    throw <| IO.userError "expected a crossing that requires a live read"
  let check target plan := SuspendExchange.checkPrefix ready 8 us target plan
  let .ok _ := check vs (some [1]) | throw <| IO.userError "alias after initialization"
  if (check vs (some [])).isOk then
    throw <| IO.userError "accepted a script that never exchanged the declarations"
  if (check [alias, seed, marker] (some [0])).isOk then
    throw <| IO.userError "moved a read into the temporal dead zone"
  -- The alias needs the initialized prefix. The last unit is deliberately
  -- outside that prefix: the family proof must transport an abrupt ending.
  let program (body : List (Nat × Stmt)) : Program :=
    ⟨"main", [⟨"main", [], body, []⟩]⟩
  let stop : Nat × Stmt := (3, .throw (.var "alias"))
  let source := program [(0, seed.stmt), (1, alias.stmt), (2, marker.stmt), stop]
  let target := program [(0, seed.stmt), (2, marker.stmt), (1, alias.stmt), stop]
  let .ok pair := LinkedBehavior.checkProbePair source target | throw <| IO.userError "link exchange"
  let .ok _ := MachineFamily.checkPair pair | throw <| IO.userError "uniform alias with abrupt suffix"
  if (SuspendExchange.checkPair pair 3 0 (some [])).isOk then
    throw <| IO.userError "accepted stale positions for a linked pair"
  let changed := program [(0, seed.stmt), (2, marker.stmt), (1, alias.stmt), (3, .throw (.var "seed"))]
  if (MachineFamily.check source changed).isOk then
    throw <| IO.userError "accepted a changed suffix"

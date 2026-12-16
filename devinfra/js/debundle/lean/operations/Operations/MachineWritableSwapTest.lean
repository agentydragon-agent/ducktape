module

import Operations.MachineWritableSwap

open CoreJS EsmSplit.Approaches.Operations

private def exercise (kind : DeclKind) : IO Unit := do
  let first := if kind == .var then Stmt.decl .const "seed" (.num 7)
    else .expr (.assign (.var "x") (.num 7))
  let p := Program.single [first, .decl .var "x" (.num 3), .decl kind "y" (.num 5),
    .throw (.binary .add (.var "x") (.var "y"))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "could not link literal declarations")
  let [pre, x, y, last] := unitsOf linked | throw (IO.userError "missing units")
  let some ⟨same⟩ := MachineWritableSwap.check? ready [pre] x y [last]
    | throw (IO.userError "rejected distinct literal writes")
  have _atBoundary := same World.probe [] 2
  let .throw (.num result) _ := Machine.runUnits 32 [pre, y, x, last] ready
    | throw (IO.userError "lost the abrupt tail")
  unless result == 8 do throw (IO.userError "wrong value after the swap")
  for n in [2, 3] do
    let .fuel := Machine.runUnits n [x,y] ready | throw (IO.userError "finished a literal too early")
  let .ok () _ := Machine.runUnits 4 [x,y] ready | throw (IO.userError "literal writes need four ticks")
  let some dest := x.env.vars.lookup "x" | throw (IO.userError "missing x")
  let alias := {y.env with vars := ("y", dest) :: y.env.vars}
  if (MachineWritableSwap.check? ready [] x (y.id, y.stmt, alias) []).isSome then
    throw (IO.userError "exchanged two writes to the same cell")
  if kind == .const then
    let some target := y.env.vars.lookup "y" | throw (IO.userError "missing y")
    let writeY : LinkedUnit := (y.id, .decl .var "y" (.num 5), y.env)
    if (MachineWritableSwap.check? ready [] x writeY []).isSome then
      throw (IO.userError "accepted a var write to an uninitialized cell")
    if (MachineWritableSwap.check? (ready.assign target (.num 1)) [] x writeY []).isSome then
      throw (IO.userError "accepted a var write to a read-only cell")

private def readsAfterWrites : IO Unit := do
  let p := Program.single [
    .decl .const "seed" (.num 7),
    .expr (.assign (.var "x") (.num 9)),
    .expr (.assign (.var "y") (.num 3)),
    .decl .var "y" (.var "seed"),
    .decl .const "copy" (.var "x"),
    .decl .var "x" (.num 5),
    .throw (.binary .add (.var "y") (.var "copy"))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "could not link alias declarations")
  let [seed, putX, putY, y, copy, x, last] := unitsOf linked
    | throw (IO.userError "missing alias units")
  let pre := [seed, putX, putY]
  let queued := {ready with jobs := #[.reaction .fulfill none none (.num 1)]}
  let some ⟨same⟩ := MachineWritableSwap.checkAt? ready pre y copy [x, last]
    | throw (IO.userError "rejected independent reads after writes")
  have _withJobs := same World.probe queued 30 rfl
  let .throw (.num result) final := Machine.runUnits 32 (pre ++ [copy, y, x, last]) queued
    | throw (IO.userError "lost the tail after two alias reads")
  unless result == 16 && final.jobs == queued.jobs do
    throw (IO.userError "alias used a stale value or changed a pending reaction")
  let accepted := fun a b => (MachineWritableSwap.check? ready pre a b []).isSome
  unless accepted x y && accepted y x do
    throw (IO.userError "rejected a literal crossing an independent alias")
  if accepted x copy || accepted copy x then
    throw (IO.userError "moved a write across a read of its binding")
  if (MachineWritableSwap.check? ready [putX, putY] y copy []).isSome then
    throw (IO.userError "accepted an alias before its const was initialized")
  let some source := seed.env.vars.lookup "seed" | throw (IO.userError "missing seed")
  let hidden := {copy.env with vars := ("x", source) :: copy.env.vars}
  if (MachineWritableSwap.check? ready [putX, putY] (copy.id, copy.stmt, hidden) x []).isSome then
    throw (IO.userError "ignored a shadowing uninitialized source")
  let denied : LinkedUnit := (putX.id, putX.stmt, {putX.env with vars := ("x", source) :: putX.env.vars})
  let some ⟨_⟩ := MachineWritableSwap.check? ready [seed, denied] y copy []
    | throw (IO.userError "needed a successful prefix to certify a shared throw")
  let .throw (.error .type _) _ := Machine.runUnits 32 [seed, denied, copy, y] queued
    | throw (IO.userError "lost the error assigning a constant")

private def member (kind : DeclKind) : IO Unit := do
  let get := Expr.get (.prim (.globalRef "Object") []) (.str "defineProperty")
  let p := Program.single [.expr (.num 1), .decl kind "x" get, .decl .var "y" (.num 42),
    .decl .const "z" (.regexp ⟨"a", ""⟩)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "could not link member declarations")
  let [pre, x, y, alloc] := unitsOf linked | throw (IO.userError "missing member units")
  let world := HostPremises.ecmascript.specialize World.probe
  let ps := [HostPromise.ecmascript]
  let ⟨admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
    (HostPremises.satisfied_specialize HostPremises.ecmascript World.probe) ps)
  let start := LinkedBehavior.linkState world [] ready
  let stop : LinkedUnit := (pre.id, .throw (.num 7), pre.env)
  for (a, b) in [(x, y), (y, x)] do
    for first in [pre, stop] do
      let some ⟨same⟩ := MachineWritableSwap.scheduleIn? ps ready [first, a, b] [first, b, a]
        | throw (IO.userError "member exchange needs a predictable prefix")
      have _boundary := same world admitted [] 8
    let .throw (.num 7) _ := Machine.runUnits 10 [stop, a, b] start
      | throw (IO.userError "lost shared throw")
    let .fuel := Machine.runUnits 9 [pre, a, b] start | throw (IO.userError "member finished early")
    let .ok () t := Machine.runUnits 10 [pre, a, b] start | throw (IO.userError "member ran short")
    let .ok (.host name) _ := readVar x.env "x" t | throw (IO.userError "lost member value")
    unless name == Object.definePropertyHandle do throw (IO.userError "wrong member value")
  let some dst := x.env.vars.lookup "x" | throw (IO.userError "missing destination")
  let sum : LinkedUnit := (y.id, .decl .var "y" (.binary .add (.num 1) (.num 2)), y.env)
  for (a, b) in [(sum, x), (x, sum)] do
    let some _ := MachineWritableSwap.scheduleIn? ps ready [pre, a, b] [pre, b, a]
      | throw (IO.userError "member could not cross arithmetic assignment")
    let .ok () t := Machine.runUnits 10 [pre, a, b] start | throw (IO.userError "failed member and sum")
    let .ok (.num n) _ := readVar y.env "y" t | throw (IO.userError "lost sum")
    unless n == 3 do throw (IO.userError "wrong sum")
  for (a, b) in [(x, alloc), (alloc, x)] do
    for first in [pre, stop] do
      if (MachineWritableSwap.scheduleIn? ps ready [first, a, b] [first, b, a]).isNone then
        throw (IO.userError "member cannot cross an independent allocation")
    let .ok () t := Machine.runUnits 10 [pre, a, b] start | throw (IO.userError "failed allocation")
    let .ok (.obj obj) _ := readVar alloc.env "z" t | throw (IO.userError "missing allocation")
    unless obj.region == alloc.id+1 do throw (IO.userError "wrong allocation region")
  let foreign : LinkedUnit := (pre.id, x.stmt, x.env)
  if (MachineWritableSwap.checkIn? ps ready [] foreign y []).isNone then
    throw (IO.userError "independent writes need only disjoint cells")
  if (MachineWritableSwap.check? ready [pre] x alloc []).isSome ||
      (MachineWritableSwap.checkIn? ps ready [] foreign alloc []).isSome then
    throw (IO.userError "ignored missing host evidence or foreign destination")
  let alias : LinkedUnit := (y.id, y.stmt, {y.env with vars := ("y", dst) :: y.env.vars})
  let shadow : LinkedUnit := (x.id, .decl kind "x" (.get (.var "y") (.str "defineProperty")), x.env)
  if (MachineWritableSwap.checkIn? [] ready [pre] x y []).isSome ||
      (MachineWritableSwap.checkIn? ps ready [pre] x alias []).isSome ||
      (MachineWritableSwap.checkIn? ps ready [pre] shadow y []).isSome then
    throw (IO.userError "ignored missing evidence, aliasing or shadowing")

/-- The pattern alone supplies no liveness proof. A successful assignment
through the call establishes one even though the call writes x first. -/
private def readsAfterCall : IO Unit := do
  let p := Program.single [
    .bind .let_ (.object [(.str "x", .name "x")]) (.obj [.init (.str "x") (.num 1)]),
    .decl .const "f" (.func (.mk (.fixed "f") .normal true []
      [.expr (.assign (.var "x") (.num 7)), .ret (.num 42)])),
    .expr (.assign (.var "x") (.call (.var "f") [])),
    .decl .const "copy" (.var "x"),
    .decl .const "peer" (.num 0)]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "could not link call assignment")
  let [init, fn, put, copy, peer] := unitsOf linked | throw (IO.userError "missing call units")
  let pre := [init, fn, put]
  let some _ := MachineWritableSwap.checkAt? ready pre copy peer []
    | throw (IO.userError "lost the successful assignment after a call")
  let some dest := copy.env.vars.lookup "copy" | throw (IO.userError "missing copy")
  let .ok () done := Machine.runUnits 64 (pre ++ [peer, copy]) ready
    | throw (IO.userError "assignment or swap stopped")
  unless done.cellAt dest == some ⟨some (.num 42), false⟩ do
    throw (IO.userError "copied the intermediate write instead of the call result")

private def closedCalculations : IO Unit := do
  let sum := Expr.binary .add (.num 2) (.num 3)
  let comma := Expr.seq (.num 1) (.num 2)
  let p := Program.single [.decl .const "x" (.unary .neg sum),
    .decl .let_ "y" (.binary .mul (.num 3) (.num 4)), .decl .const "z" comma]
  let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link arithmetic")
  let [x, y, z] := unitsOf linked | throw (IO.userError "missing arithmetic declarations")
  let some ⟨same⟩ := MachineWritableSwap.check? ready [] x y []
    | throw (IO.userError "rejected closed arithmetic")
  -- Two literals and three binary steps, two for negation and three for the declaration.
  have _short := same World.probe [] 7
  have _exact := same World.probe [] 8
  for order in [[x, y], [y, x]] do
    let .fuel := Machine.runUnits 9 order ready | throw (IO.userError "arithmetic completed early")
    let .ok () t := Machine.runUnits 10 order ready | throw (IO.userError "wrong arithmetic cost")
    let .ok (.num a) _ := readVar x.env "x" t | throw (IO.userError "missing x")
    let .ok (.num b) _ := readVar y.env "y" t | throw (IO.userError "missing y")
    unless a == -5 && b == 12 do throw (IO.userError "wrong arithmetic values")
  let some _ := MachineWritableSwap.check? ready [] z y []
    | throw (IO.userError "rejected a closed comma expression")
  for order in [[z, y], [y, z]] do
    let .ok () t := Machine.runUnits 32 order ready | throw (IO.userError "comma swap stopped")
    let .ok (.num result) _ := readVar z.env "z" t | throw (IO.userError "missing comma result")
    unless result == 2 do throw (IO.userError "wrong comma result after swap")
  let some dest := x.env.vars.lookup "x" | throw (IO.userError "missing target")
  let alias := {y.env with vars := ("y", dest) :: y.env.vars}
  if (MachineWritableSwap.check? ready [] x (y.id, y.stmt, alias) []).isSome then
    throw (IO.userError "arithmetic overwrote the other destination")
  for operand in [Expr.var "x", .call (.var "read") [], .obj []] do
    let changed : LinkedUnit := (y.id, .decl .let_ "y" (.binary .add operand (.num 1)), y.env)
    if (MachineWritableSwap.check? ready [] x changed []).isSome then
      throw (IO.userError "treated a read, call or coercion as closed arithmetic")

/-- The call changes a captured binding before the exchange. A linked
budget cannot predict this prefix, but its successful run keeps live cells. -/
private def arraysAfterCall (kind : DeclKind) : IO Unit := do
  let put := Expr.func (.mk (.fixed "") .arrow false [] [.expr (.assign (.var "live") (.num 7))])
  let read := Expr.func (.mk (.fixed "self") .normal true [] [.ret (.var "saved")])
  let sum := Expr.binary .add (.num 1) (.num 2)
  let p := Program.single [
    .decl .let_ "live" (.num 0), .expr (.call put []),
    .decl kind "values" (.arr [read, sum, .var "live"]),
    .decl .var "saved" StableIntrinsic.standardMathPI.readExpr]
  let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link array")
  let [seed, call, values, saved] := unitsOf linked | throw (IO.userError "missing array units")
  let pre := [seed, call]
  let ps := [HostPromise.ecmascript]
  if (MachinePrefix.prefixBudgetWith? (MachinePrefix.admitted ps) ready pre).isSome then
    throw (IO.userError "expected a prefix outside the linked budget")
  let start := LinkedBehavior.linkState (HostPremises.ecmascript.specialize World.probe) [] ready
  let .ok () reached := Machine.runUnits 64 pre start | throw (IO.userError "prefix failed")
  for (a, b) in [(values, saved), (saved, values)] do
    let before := pre ++ [a, b]
    let after := pre ++ [b, a]
    if (MachineWritableSwap.scheduleIn? ps ready before after).isNone ||
        (MachineWritableSwap.schedule? ready before after).isSome then
      throw (IO.userError "wrong array exchange admission")
    let .fuel := Machine.runUnits 21 [a, b] reached | throw (IO.userError "array finished early")
    let .ok () t := Machine.runUnits 22 [a, b] reached | throw (IO.userError "array stopped")
    let .ok (.obj addr) _ := readVar values.env "values" t | throw (IO.userError "missing values")
    let some obj := t.objAt addr | throw (IO.userError "missing array object")
    let some (.data (.obj fn) true true true) := obj.props.lookup (.str "0")
      | throw (IO.userError "missing callback")
    let .ok pi _ := readVar saved.env "saved" t | throw (IO.userError "missing peer value")
    let .ok result _ := Machine.call 32 (.obj fn) .undef [] t | throw (IO.userError "callback failed")
    unless result == pi && obj.props.lookup (.str "1") == some (.data (.num 3) true true true) &&
        obj.props.lookup (.str "2") == some (.data (.num 7) true true true) do
      throw (IO.userError "stale capture, arithmetic or reached read")
  let array := fun e => ((values.id, .decl kind "values" (.arr [read, sum, e]), values.env) : LinkedUnit)
  let accepts := fun u => (MachineWritableSwap.checkIn? ps ready pre u saved []).isSome
  unless accepts (array (.arr [.var "live"])) do throw (IO.userError "lost nested array")
  let nested := fun e => array (.obj [.init (.str "items") (.arr [sum, e])])
  unless accepts (nested (.var "live")) do throw (IO.userError "lost live read in nested field")
  if accepts (nested (.var "saved")) then throw (IO.userError "read a peer through a nested field")
  let some peer := saved.env.vars.lookup "saved" | throw (IO.userError "missing peer cell")
  let shadow := {values.env with vars := ("live", peer) :: values.env.vars}
  if accepts (values.id, values.stmt, shadow) ||
      (MachineWritableSwap.checkIn? ps ready [] values saved []).isSome then
    throw (IO.userError "read a peer-owned or uninitialized binding")
  for bad in [Expr.var "saved", .spreadArg (.arr []), .call read [], .binary .add (.obj []) (.num 1)] do
    if accepts (array bad) then throw (IO.userError "accepted eager read, spread, call or object coercion")

private def reachedCalculations : IO Unit := do
  let p := Program.single [
    .decl .let_ "seed" (.num 2),
    .expr (.assign (.var "seed") (.num 6)),
    .decl .const "x" (.binary .add (.var "seed") (.num 3)),
    .decl .const "y" (.binary .mul (.var "seed") (.num 7)),
    .throw (.binary .add (.var "x") (.var "y"))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "could not link arithmetic after assignment")
  let [seed, put, x, y, last] := unitsOf linked | throw (IO.userError "missing arithmetic units")
  for (a, b) in [(x, y), (y, x)] do
    let pre := [seed, put]
    unless (MachineWritableSwap.check? ready pre a b [last]).isSome do
      throw (IO.userError "rejected arithmetic on the updated seed")
    let .throw (.num value) _ := Machine.runUnits 32 (pre ++ [a,b,last]) ready
      | throw (IO.userError "lost the throwing suffix")
    unless value == 51 do throw (IO.userError "read a stale seed")
    if (MachineWritableSwap.check? ready [] seed a []).isSome then
      throw (IO.userError "moved a calculation into the temporal dead zone")

public def main : IO Unit := do
  reachedCalculations
  for kind in [DeclKind.var, .const] do arraysAfterCall kind
  member .var
  member .const
  exercise .const
  exercise .var
  readsAfterWrites
  readsAfterCall
  closedCalculations

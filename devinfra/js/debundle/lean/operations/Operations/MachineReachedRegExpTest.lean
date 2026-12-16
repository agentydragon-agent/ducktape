module

import Operations.MachineReachedRegExp
import Operations.MachineWritableSwap
import Operations.Schedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def facts : HostPremises := {refs := [(.binding "RegExp", .identity IntrinsicName.regExp)]}

private def lookup {w : World} (s : State w) :
    MachineExchange.Lookup (fun _ t => ∀ c, t.cellAt c = s.cellAt c) := fun c =>
  match cell : s.cellAt c with
  | some ⟨some old, mutable⟩ => some ⟨mutable, fun same => ⟨old, (same c).trans cell⟩⟩
  | _ => none

private def check (kind : DeclKind) : IO Unit := do
  let ctor := Expr.prim (.globalRef "RegExp") []
  let p := Program.single [.expr (.num 1), .decl kind "x" (.new ctor [.str "x"]), .decl .var "y" (.num 42)]
  let w := facts.specialize World.probe
  let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link")
  let [first, rx, peer] := unitsOf linked | throw (IO.userError "units")
  let start := linkState w [] ready
  let .ok () reached := Machine.runUnits 14 [first] start | throw (IO.userError "prefix")
  let ps := [HostPromise.observations "constructor" facts]
  let accepts := MachineReachedRegExp.check? ps (lookup reached)
  let some _ := accepts rx peer.id | throw (IO.userError "missing construction law")
  let blind := MachineReachedRegExp.check? ps (P := fun _ _ => True) (fun _ => none)
  if (blind rx peer.id).isSome == (kind == .var) then
    throw (IO.userError "wrong var writability requirement")
  if (MachineReachedRegExp.check? [] (lookup reached) rx peer.id).isSome then
    throw (IO.userError "missing host promise")
  for bad in [Expr.new (.var "RegExp") [.str "x"], .new ctor [.str "["], .new ctor [.var "y"]] do
    if (accepts (rx.id, .decl kind "x" bad, rx.env) peer.id).isSome then
      throw (IO.userError "accepted shadow, invalid pattern or dynamic argument")
  let foreign : LinkedUnit := (rx.id, .decl kind "y" (.new ctor [.str "x"]), rx.env)
  if (accepts foreign peer.id).isSome then throw (IO.userError "foreign target")
  let stop : LinkedUnit := (first.id, .throw (.num 7), first.env)
  let dependent : LinkedUnit := (peer.id, .decl .var "y" (.var "x"), peer.env)
  for (a, b) in [(rx, peer), (peer, rx)] do
    for pre in [first, stop] do
      if (MachineWritableSwap.scheduleIn? ps ready [pre, a, b] [pre, b, a]).isNone then
        throw (IO.userError "failed to exchange after prefix")
    let (x, y) := if a.id == rx.id then (rx, dependent) else (dependent, rx)
    if (MachineWritableSwap.check? ready [first] a b []).isSome ||
        (MachineWritableSwap.checkIn? ps ready [first] x y []).isSome then
      throw (IO.userError "missing constructor evidence or dependent peer")
    let .throw (.num 7) _ := Machine.runUnits 14 [stop, a, b] start | throw (IO.userError "lost throw")
    let order := [a, b]
    let .fuel := Machine.runUnits 13 order reached | throw (IO.userError "finished early")
    let .ok () t := Machine.runUnits 14 order reached | throw (IO.userError "failed at threshold")
    let .ok (.obj a) _ := readVar rx.env "x" t | throw (IO.userError "missing instance")
    let some obj := t.objAt a | throw (IO.userError "missing object")
    let .regexp data := obj.kind | throw (IO.userError "wrong instance")
    unless a.region == rx.id+1 && data == ⟨"x", ""⟩ do throw (IO.userError "wrong region or pattern")

/-- The common prefix is not a declaration with a fixed budget. The
exchange must use the two independent allocations at the reached state. -/
private def mixed (init : Expr) : IO Unit := do
  let first : Nat × Stmt := (0, .expr (.num 1))
  let literal : Nat × Stmt := (1, .decl .var "y" init)
  let ctor : Nat × Stmt := (2, .decl .var "x" (.new (.prim (.globalRef "RegExp") []) [.str "x"]))
  let program := fun a b => Program.mk "entry" [⟨"entry", [], [first, a, b], [("x", "x"), ("y", "y")]⟩]
  let ps := [HostPromise.observations "constructor" facts]
  let w := facts.specialize World.probe
  let pair ← IO.ofExcept (checkProbePair (program literal ctor) (program ctor literal))
  let .admitted .. ← IO.ofExcept ((checkMoveNaming ps pair true).mapError (·.reason))
    | throw (IO.userError "missing all-fuel RegExp exchange")
  let [pre, y, x] := unitsOf pair.before.linked | throw (IO.userError "mixed units")
  let ready := pair.before.ready
  if let .regexp _ := init then
    let live := MachineReachedRegExp.check? [] (lookup ready)
    let some _ := live y x.id | throw (IO.userError "literal needed a constructor promise")
    let blind := MachineReachedRegExp.check? [] (P := fun _ _ => True) (fun _ => none)
    if (blind y x.id).isSome || (live y y.id).isSome then
      throw (IO.userError "unchecked var or peer-owned destination")
  let some dst := y.env.vars.lookup "y" | throw (IO.userError "missing literal binding")
  let cells := ready.cells.modify dst.region (·.modify dst.index fun b => {b with mutable := false})
  let frozen := {ready with cells}
  if (MachineWritableSwap.checkIn? ps frozen [pre] y x []).isSome then
    throw (IO.userError "accepted an immutable literal destination")
  let .throw _ _ := Machine.runUnits 14 [pre, y, x] (linkState w [] frozen)
    | throw (IO.userError "expected immutable write to throw")
  let some target := x.env.vars.lookup "x" | throw (IO.userError "missing peer")
  let redirected : LinkedUnit := (y.id, y.stmt, {y.env with vars := ("y", target) :: y.env.vars})
  if (MachineWritableSwap.checkIn? ps ready [pre] redirected x []).isSome then
    throw (IO.userError "overwrote constructor destination")
  for (a, b) in [(y, x), (x, y)] do
    let before := [pre, a, b]
    let after := [pre, b, a]
    if (MachineWritableSwap.scheduleIn? ps ready before after).isNone ||
        (MachineWritableSwap.schedule? ready before after).isSome then
      throw (IO.userError "wrong mixed exchange admission")
    let start := linkState w [] ready
    let .fuel := Machine.runUnits 13 before start | throw (IO.userError "mixed declaration finished early")
    let .ok () t := Machine.runUnits 14 before start | throw (IO.userError "mixed declaration stopped")
    let .ok result _ := readVar y.env "y" t | throw (IO.userError "lost y")
    match init, result with
    | .obj [.init _ value], .obj a =>
      let some object := t.objAt a | throw (IO.userError "record missing")
      let some (.data actual true true true) := object.props.lookup (.str "a")
        | throw (IO.userError "missing own data property")
      unless a.region == y.id+1 do throw (IO.userError "wrong record region")
      match value, actual with
      | .num n, .num m => unless n == m do throw (IO.userError "wrong field value")
      | .func _, .obj b =>
        let some nested := t.objAt b | throw (IO.userError "missing nested closure")
        let some (.closure ..) := nested.code | throw (IO.userError "lost nested closure")
      | _, _ => throw (IO.userError "wrong field type")
    | .binary .., .num n => unless n == 3 do throw (IO.userError "wrong sum")
    | .func f, .obj a =>
      let some object := t.objAt a | throw (IO.userError "closure missing")
      let some (.closure _ env []) := object.code | throw (IO.userError "missing code")
      if f.self then
        let .ok (.obj self) _ := readVar env "self" t | throw (IO.userError "missing self")
        unless self == a do throw (IO.userError "self identity changed")
    | .regexp .., .obj _ | .arr .., .obj _ | .prim .., .obj _ => pure ()
    | _, _ => throw (IO.userError "wrong initializer result")
    let regexps := if let .regexp _ := init then [(y, "y"), (x, "x")] else [(x, "x")]
    for (unit, name) in regexps do
      let .ok (.obj addr) _ := readVar unit.env name t | throw (IO.userError "lost binding")
      let some obj := t.objAt addr | throw (IO.userError "lost allocation")
      let .regexp data := obj.kind | throw (IO.userError "wrong object")
      unless addr.region == unit.id+1 && data == ⟨name, ""⟩ do throw (IO.userError "wrong RegExp")

public def main : IO Unit := do
  for init in [Expr.regexp ⟨"y", ""⟩, .binary .add (.num 1) (.num 2), .obj [.init (.str "a") (.num 1)],
      .arr [.func (.mk (.fixed "") .arrow false [] [.ret (.num 1)])],
      .arr [.binary .add (.num 1) (.num 2)], .arr [.num 1, .num 2], .prim (.sparseArray [1]) [.num 1, .num 2]] do
    mixed init
  for named in [false, true] do
    let fn := Expr.func (.mk (.fixed "self") (if named then .normal else .arrow) named [] [.ret (.num 0)])
    mixed fn
    mixed (.obj [.init (.str "a") fn])
  for kind in [DeclKind.var, .let_, .const] do check kind

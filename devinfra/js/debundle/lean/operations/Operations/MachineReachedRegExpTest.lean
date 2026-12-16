module

import Operations.MachineReachedRegExp
import Operations.MachineWritableSwap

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

public def main : IO Unit := do
  for kind in [DeclKind.var, .let_, .const] do check kind

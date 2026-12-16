module

import Operations.MachineRegExpLiteral
import Operations.MachineUniform
import Operations.MachineWritableSwap

open CoreJS EsmSplit.Approaches.Operations

private def check (kind : DeclKind) : IO Unit := do
  let data : RegExpData := ⟨"a[bc]", "gi"⟩
  let p := Program.single [.decl .const "RegExp" .undef, .decl kind "rx" (.regexp data)]
  let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link")
  let [shadow, unit] := unitsOf linked | throw (IO.userError "units")
  if kind == .var then
    let some dst := unit.env.vars.lookup "rx" | throw (IO.userError "unlinked var")
    if (MachineUniform.destination? (P := fun _ _ => True) (fun _ => none) kind dst shadow.id).isSome then
      throw (IO.userError "unchecked var assignment")
  else
    let some ⟨same⟩ := MachineWritableSwap.check? ready [] shadow unit []
      | throw (IO.userError "literal allocation cannot cross its shadowing declaration")
    have _short := same World.probe [] 1
    have _exact := same World.probe [] 2
    let some peer := shadow.env.vars.lookup "RegExp" | throw (IO.userError "missing peer")
    let redirected := {unit.env with vars := ("rx", peer) :: unit.env.vars}
    if (MachineRegion.confined? shadow.id (unit.id, unit.stmt, redirected)).isSome then
      throw (IO.userError "literal declaration wrote outside its region")
  let .ok () s := Machine.runUnits 4 [shadow] ready | throw (IO.userError "shadow")
  let some plan := MachineRegExpLiteral.check? s unit | throw (IO.userError "missing literal budget")
  unless plan.threshold == 4 do throw (IO.userError "wrong threshold")
  let .fuel := Machine.runUnits 3 [unit] s | throw (IO.userError "finished early")
  let .ok () actual := Machine.runUnits 4 [unit] s | throw (IO.userError "exhausted")
  let .ok (.obj a) _ := readVar unit.env "rx" actual | throw (IO.userError "missing result")
  let .ok (.obj b) _ := readVar unit.env "rx" plan.next | throw (IO.userError "missing predicted result")
  unless a == b && a.region == unit.id+1 && plan.next.region == 0 do
    throw (IO.userError "wrong allocation address or region")
  let some obj := plan.next.objAt a | throw (IO.userError "missing object")
  let .regexp rx := obj.kind | throw (IO.userError "wrong kind")
  let some (.data (.num index) true false false) := obj.props.lookup (.str "lastIndex")
    | throw (IO.userError "wrong lastIndex descriptor")
  unless rx == data && index.toBits == 0 && obj.proto == some regexpProto do
    throw (IO.userError "wrong source, flags, lastIndex or prototype")
  if kind == .var then
    let some again := MachineRegExpLiteral.check? plan.next unit | throw (IO.userError "second literal")
    let .ok (.obj c) _ := readVar unit.env "rx" again.next | throw (IO.userError "second result")
    if a == c then throw (IO.userError "shared literal allocation")
  let bad : LinkedUnit := (unit.id, .decl .var "RegExp" (.regexp data), unit.env)
  let .throw _ _ := Machine.runUnits 4 [bad] s | throw (IO.userError "expected immutable write")
  for other in [bad, (p.regions, unit.stmt, unit.env),
      (unit.id, .decl kind "rx" (.new (.var "RegExp") [.str "a"]), unit.env),
      (unit.id, .decl kind "rx" (.call (.var "RegExp") [.str "a"]), unit.env)] do
    if (MachineWritableSwap.check? ready [] shadow other []).isSome then
      throw (IO.userError "unsupported uniform literal step")
    if (MachineRegExpLiteral.check? s other).isSome then throw (IO.userError "unsupported literal step")

public def main : IO Unit := do
  check .const
  check .let_
  check .var

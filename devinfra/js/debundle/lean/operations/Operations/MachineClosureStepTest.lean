module

import Operations.MachineClosureStep

open CoreJS EsmSplit.Approaches.Operations

private def checkReader (kind : DeclKind) (named : Bool) : IO Unit := do
  let f := Func.mk (.fixed "self") (if named then .normal else .arrow) named [] [.ret (.var "live")]
  let p := Program.single [
    .decl kind "read" (.func f), .decl .let_ "live" (.num 7), .decl .const "self" (.num 8),
    .expr (.assign (.var "live") (.num 9))]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "reader link failed")
  let [reader, seed, shadow, write] := unitsOf linked | throw (IO.userError "reader schedule")
  let some step := MachineClosureStep.check? ready reader | throw (IO.userError "reader refused")
  unless step.threshold == 4 && (MachineClosureStep.prefixStep? ready 0 reader).isSome do
    throw (IO.userError "wrong reader threshold")
  let .fuel := Machine.runUnits 3 [reader] ready | throw (IO.userError "reader completed too early")
  let .ok () actual := Machine.runUnits 4 [reader] ready | throw (IO.userError "reader exhausted")
  let .ok (.obj a) _ := readVar reader.env "read" step.next | throw (IO.userError "missing reader")
  let .ok (.obj b) _ := readVar reader.env "read" actual | throw (IO.userError "missing machine reader")
  unless a == b && a.region == reader.id + 1 && step.next.region == 0 do
    throw (IO.userError "wrong allocation address or region")
  let some o := step.next.objAt a | throw (IO.userError "missing closure")
  let some (.closure _ closed []) := o.code | throw (IO.userError "wrong closure code")
  unless closed.vars.lookup "live" == reader.env.vars.lookup "live" do
    throw (IO.userError "lost live capture")
  if named then
    let .ok (.obj self) _ := readVar closed "self" step.next | throw (IO.userError "missing self")
    let some (.data (.obj proto) ..) := o.props.lookup (.str "prototype")
      | throw (IO.userError "missing prototype")
    let some obj := step.next.objAt proto | throw (IO.userError "missing prototype allocation")
    let some (.data (.obj ctor) ..) := obj.props.lookup (.str "constructor")
      | throw (IO.userError "missing prototype constructor")
    unless self == a && ctor == a && closed.vars.lookup "self" != reader.env.vars.lookup "self" do
      throw (IO.userError "self did not shadow the outer binding")
  else if (o.props.lookup (.str "prototype")).isSome then
    throw (IO.userError "arrow acquired a prototype")
  let .ok () before := Machine.runUnits 16 [seed, shadow] step.next | throw (IO.userError "seed failed")
  let .ok (.num first) read := Machine.call 32 (.obj a) .undef [] before | throw (IO.userError "first read")
  let .ok () after := Machine.runUnits 16 [write] read | throw (IO.userError "write failed")
  let .ok (.num second) _ := Machine.call 32 (.obj a) .undef [] after | throw (IO.userError "second read")
  unless first == 7 && second == 9 do throw (IO.userError "reader kept a stale value")
  let assign (name : Name) : LinkedUnit := (reader.id, .decl .var name (.func f), reader.env)
  for (s, name) in [(ready, "live"), (before, "self"), (ready, "missing")] do
    let .throw _ _ := Machine.runUnits 4 [assign name] s | throw (IO.userError "expected a failed var write")
    if (MachineClosureStep.check? s (assign name)).isSome then
      throw (IO.userError "accepted a throwing var write")
  if (MachineClosureStep.check? ready (p.regions, reader.stmt, reader.env)).isSome then
    throw (IO.userError "accepted a missing allocation region")

public def main : IO Unit := do
  checkReader .const true
  checkReader .let_ false
  checkReader .var true

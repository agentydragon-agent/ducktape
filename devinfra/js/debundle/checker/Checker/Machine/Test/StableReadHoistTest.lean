module

import Checker.Machine.Exchange
import Checker.Machine.Prefix
import EsmSplit.CoreJS.Modules.LinkWorld

open CoreJS CoreJS.LinkedBehavior Debundle.Checker

public def main : IO Unit := do
  let capture := Expr.get (.prim (.globalRef "Object") []) (.str "defineProperty")
  let p := Program.single [
    .decl .const "define" capture,
    .funDecl (.mk (.fixed "ping") .normal false [] []),
    .decl .const "Box" (.obj [])]
  let w := HostPremises.ecmascript.specialize World.probe
  let .ok linked ready := link p (initialState w p.regions []) |
    throw (IO.userError "link")
  let [read, ping, box] := unitsOf linked | throw (IO.userError "schedule")
  have admittedWorld : HostPromise.Worlds [.ecmascript] w := by
    intro promise hit
    obtain rfl := List.mem_singleton.mp hit
    exact HostPremises.ecmascript.satisfied_specialize World.probe
  let contract := MachineProjection.Contract.admitted admittedWorld
  let some projected := MachineProjection.project contract ready read.env capture |
    throw (IO.userError "stable descriptor projection missing")
  unless projected.value == .host Object.definePropertyHandle do
    throw (IO.userError "wrong descriptor projection")
  match ping.stmt with
  | .funDecl pingFn =>
    unless pingFn.body.isEmpty do throw (IO.userError "expected empty function body")
  | _ => throw (IO.userError "expected empty function declaration")
  let .ok probeLinked probeReady := link p (initialState World.probe p.regions []) |
    throw (IO.userError "probe link")
  let [_, probePing, probeBox] := unitsOf probeLinked | throw (IO.userError "probe schedule")
  unless (MachinePrefix.sharedRow? probeReady probePing).isSome &&
      (MachinePrefix.sharedRow? probeReady probeBox).isSome do
    throw (IO.userError "empty-hoist or fresh-object row budget missing")
  unless (MachinePrefix.compare? probeReady [probePing, probeBox] [probeBox, probePing]).isSome do
    throw (IO.userError "fresh object did not commute with empty hoist")
  unless (MachineExchange.checkSchedule? [read, ping] [ping, read] 128 ready
      (contract := contract)).isSome do
    throw (IO.userError "stable-read/hoist pair did not pass the exact route")
  let otherCapture := Expr.get (.prim (.globalRef "Object") []) (.str "keys")
  let otherProgram := Program.single [
    .decl .const "keys" otherCapture,
    .funDecl (.mk (.fixed "ping") .normal false [] [])]
  let .ok otherLinked otherReady := link otherProgram
      (initialState w otherProgram.regions []) |
    throw (IO.userError "other intrinsic link")
  let [otherRead, otherPing] := unitsOf otherLinked | throw (IO.userError "other schedule")
  if (MachineProjection.project contract otherReady otherRead.env otherCapture).isSome then
    throw (IO.userError "unpromised Object.keys capture was projected")
  if (MachineExchange.checkSchedule? [otherRead, otherPing] [otherPing, otherRead] 128 otherReady
      (contract := contract)).isSome then
    throw (IO.userError "unpromised host capture passed stable-read route")
  let helperWrite : LinkedUnit := (read.id + 10,
    .expr (.assign (.var "define") (.num 0)), read.env)
  if (MachineExchange.checkSchedule? [read, helperWrite] [helperWrite, read] 128 ready
      (contract := contract)).isSome then
    throw (IO.userError "helper reassignment crossed its captured read")

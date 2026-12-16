module

import Operations.MachineStableSwap

open CoreJS EsmSplit.Approaches.Operations

private def checkPair (s : State World.probe) (a b : LinkedUnit) : IO Unit := do
  for (x,y) in [(a,b), (b,a)] do
    unless (MachineStableSwap.check? [.ecmascript] s 3 [x,y] [y,x]).isSome do
      throw (IO.userError "missing promised swap")
    if (MachineStableSwap.check? [] s 3 [x,y] [y,x]).isSome then
      throw (IO.userError "accepted an unpromised intrinsic")

public def main : IO Unit := do
  let p := Program.single [.decl .const "marker" (.num 1),
    .decl .var "saved" (.get (.prim (.globalRef "Object") []) (.str "defineProperty"))]
  let .ok linked s := link p (initialState World.probe p.regions []) | throw (IO.userError "capture link")
  let [marker, saved] := unitsOf linked | throw (IO.userError "capture schedule")
  checkPair s marker saved
  let moved := {p with modules := p.modules.map fun m => {m with body := m.body.reverse}}
  let pair ← IO.ofExcept (LinkedBehavior.checkProbePair p moved)
  let _ ← IO.ofExcept (MachineStableSwap.linked? [.ecmascript] pair 3)
  if (MachineStableSwap.linked? [] pair 3).isOk || (MachineStableSwap.linked? [.ecmascript] pair 2).isOk then
    throw (IO.userError "missing promise or insufficient fuel on actual links")
  let .decl _ _ rhs := saved.stmt | throw (IO.userError "capture declaration")
  let invalid : LinkedUnit := (saved.id, .decl .var "marker" rhs, saved.env)
  if (MachineStableSwap.step? [.ecmascript] s 3 invalid).isSome then
    throw (IO.userError "uninitialized destination")
  let q := Program.single [
    .decl .const "options" (.obj [.init (.str "label") (.str "short")]),
    .decl .const "label" (.get (.var "options") (.str "label")),
    .decl .const "angle" (.get (.prim (.globalRef "Math") []) (.str "PI"))]
  let .ok linked t := link q (initialState World.probe q.regions []) | throw (IO.userError "member link")
  let [record, label, angle] := unitsOf linked | throw (IO.userError "member schedule")
  let .ok () reached := Machine.runUnits 64 [record] t | throw (IO.userError "member prefix")
  checkPair reached label angle
  let .ok (.obj addr) _ := readVar label.env "options" reached | throw (IO.userError "member receiver")
  let .ok () getter := defineOwn addr (.str "label") {get := some .undef} reached
    | throw (IO.userError "descriptor change")
  for state in [t, getter] do
    if (MachineStableSwap.check? [.ecmascript] state 3 [label,angle] [angle,label]).isSome then
      throw (IO.userError "TDZ or accessor")
  let .decl _ _ read := angle.stmt | throw (IO.userError "angle declaration")
  let clobber : LinkedUnit := (angle.id, .decl .const "options" read, angle.env)
  if (MachineStableSwap.check? [.ecmascript] reached 3 [label,clobber] [clobber,label]).isSome then
    throw (IO.userError "overwrote the receiver binding")

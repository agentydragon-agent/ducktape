module

import Operations.MachineStableSwap

open CoreJS EsmSplit.Approaches.Operations

private def checkBoundary (s : State World.probe) (us : List LinkedUnit) (cost : Nat) : IO Unit := do
  let some ⟨actual, _, _⟩ := MachineStableSwap.prefix? [.ecmascript] s us
    | throw (IO.userError "missing stable prefix")
  unless actual == cost do throw (IO.userError s!"expected threshold {cost}, got {actual}")
  let w := HostPremises.ecmascript.specialize World.probe
  let initial := LinkedBehavior.linkState w [] s
  let .fuel := Machine.runUnits (cost-1) us initial | throw (IO.userError "completed early")
  let .ok () _ := Machine.runUnits cost us initial | throw (IO.userError "missed threshold")

private def checkPair (s : State World.probe) (a b : LinkedUnit) : IO Unit := do
  for (x,y) in [(a,b), (b,a)] do
    checkBoundary s [x,y] 10
    unless (MachineStableSwap.checkAt? [.ecmascript] s 0 [x,y] [y,x]).isSome do
      throw (IO.userError "missing promised swap")
    if (MachineStableSwap.check? [] s 3 [x,y] [y,x]).isSome then
      throw (IO.userError "accepted an unpromised intrinsic")

public def main : IO Unit := do
  let p := Program.single [.decl .const "marker" (.num 1),
    .decl .var "saved" (.get (.prim (.globalRef "Object") []) (.str "defineProperty"))]
  let .ok linked s := link p (initialState World.probe p.regions []) | throw (IO.userError "capture link")
  let [marker, saved] := unitsOf linked | throw (IO.userError "capture schedule")
  checkBoundary s [marker] 4
  checkBoundary s [saved] 10
  checkPair s marker saved
  let moved := {p with modules := p.modules.map fun m => {m with body := m.body.reverse}}
  let pair ← IO.ofExcept (LinkedBehavior.checkProbePair p moved)
  let _ ← IO.ofExcept (MachineStableSwap.linked? [.ecmascript] pair 0)
  if (MachineStableSwap.linked? [] pair 0).isOk then
    throw (IO.userError "missing promise on actual links")
  let .decl _ _ rhs := saved.stmt | throw (IO.userError "capture declaration")
  let invalid : LinkedUnit := (saved.id, .decl .var "marker" rhs, saved.env)
  if (MachineStableSwap.step? [.ecmascript] s invalid).isSome then
    throw (IO.userError "uninitialized destination")
  let q := Program.single [
    .decl .const "options" (.obj [.init (.str "label") (.str "short")]),
    .decl .const "label" (.get (.var "options") (.str "label")),
    .decl .const "angle" (.get (.prim (.globalRef "Math") []) (.str "PI"))]
  let .ok linked t := link q (initialState World.probe q.regions []) | throw (IO.userError "member link")
  let [record, label, angle] := unitsOf linked | throw (IO.userError "member schedule")
  let .ok () reached := Machine.runUnits 64 [record] t | throw (IO.userError "member prefix")
  checkBoundary reached [label] 8
  checkPair reached label angle
  let literal : LinkedUnit := (label.id, .decl .const "label" (.str "short"), label.env)
  if (MachineStableSwap.checkAt? [] reached 7 [literal] [label]).isSome then
    throw (IO.userError "only the literal finishes at seven")
  unless (MachineStableSwap.checkAt? [] reached 8 [literal] [label]).isSome do
    throw (IO.userError "same value once both finish")
  let .ok (.obj addr) _ := readVar label.env "options" reached | throw (IO.userError "member receiver")
  let .ok () getter := defineOwn addr (.str "label") {get := some .undef} reached
    | throw (IO.userError "descriptor change")
  for state in [t, getter] do
    if (MachineStableSwap.check? [.ecmascript] state 3 [label,angle] [angle,label]).isSome then
      throw (IO.userError "TDZ or accessor")
  let .decl _ _ read := angle.stmt | throw (IO.userError "angle declaration")
  let immutable : LinkedUnit := (angle.id, .decl .var "options" read, angle.env)
  if (MachineStableSwap.step? [.ecmascript] reached immutable).isSome then
    throw (IO.userError "immutable destination")
  let clobber : LinkedUnit := (angle.id, .decl .const "options" read, angle.env)
  if (MachineStableSwap.check? [.ecmascript] reached 3 [label,clobber] [clobber,label]).isSome then
    throw (IO.userError "overwrote the receiver binding")

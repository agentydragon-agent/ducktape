module

import Operations.MachineCalleeFrame
import Operations.MachineWritableSwap

open CoreJS EsmSplit.Approaches.Operations

/-- Both prefixes suspend with a pending reaction. Only one can reach
the callee indirectly through the async function's captured bindings. -/
private def exercise (replace : Bool) : IO Unit := do
  let make := Func.mk (.fixed "make") .normal false [] [.ret (.num 8)]
  let target := if replace then "make" else "live"
  let start := Func.mk (.fixed "start") .asyncFn false [] [
    .expr (.assign (.var target) (.num 9)), .expr (.prim .awaitValue [.num 2]), .ret (.var "answer")]
  let p := Program.single [.decl .let_ "live" (.num 0), .funDecl start,
    .decl .const "result" (.call (.var "start") []), .funDecl make,
    .decl .const "marker" (.num 7), .decl .const "answer" (.call (.var "make") [])]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "link failed")
  let [seed, _, call, _, peer, answer] := unitsOf linked | throw (IO.userError "unexpected schedule")
  let some src := answer.env.vars.lookup "make" | throw (IO.userError "missing callee")
  let some ⟨some (.obj fn), _⟩ := ready.cellAt src | throw (IO.userError "missing closure")
  let pre := [seed, call]
  for (a, b) in [(answer, peer), (peer, answer)] do
    if (MachineWritableSwap.check? ready pre a b []).isSome == replace then
      throw (IO.userError "moved a call despite an indirect replacement, or lost its original supplier")
  let checked := MachineCalleeFrame.check? ready pre src fn
  match ran : Machine.runUnits 128 pre (LinkedBehavior.linkState World.probe [] ready) with
  | .ok () paused =>
    unless paused.jobs.size == 1 do throw (IO.userError "expected one pending reaction")
    if let some ⟨kept⟩ := checked then
      if replace then throw (IO.userError "missed indirect callee write")
      have _retain := kept World.probe [] 128 paused ran
      let .ok () done := Machine.runUnits 13 [answer] paused | throw (IO.userError "call failed")
      let .ok (.num v) _ := readVar answer.env "answer" done | throw (IO.userError "missing answer")
      unless v == 8 do throw (IO.userError "wrong callee")
    else
      unless replace && (paused.cellAt src).bind Binding.value == some (.num 9) do
        throw (IO.userError "unexpected isolation refusal")
  | _ => throw (IO.userError "prefix failed")

/-- The two current prefixes when the call crosses the marker and spare
after the alias has moved. The suspended consumer captures answer and
alias, but not the supplier of answer. -/
private def mixed : IO Unit := do
  let start := Func.mk (.fixed "start") .asyncFn false [] [
    .decl .const "delta" (.prim .awaitValue [.num 2]),
    .ret (.binary .add (.binary .add (.var "answer") (.var "alias")) (.var "delta"))]
  let make := Func.mk (.fixed "make") .normal false [] [.ret (.num 8)]
  let p := Program.single [.funDecl start, .decl .const "result" (.call (.var "start") []),
    .funDecl make, .decl .var "seed" (.num 32), .decl .const "spare" (.str "spare"),
    .decl .const "alias" (.var "seed"), .decl .const "marker" (.str "ready"),
    .decl .const "answer" (.call (.var "make") [])]
  let .ok linked ready := link p (initialState World.probe p.regions [])
    | throw (IO.userError "mixed link")
  let [_, call, _, seed, spare, alias, marker, answer] := unitsOf linked
    | throw (IO.userError "mixed schedule")
  let some src := answer.env.vars.lookup "make" | throw (IO.userError "missing supplier")
  let some ⟨some (.obj fn), _⟩ := ready.cellAt src | throw (IO.userError "missing supplier object")
  let source := [call, seed, spare, alias, marker, answer]
  let target := [call, seed, alias, answer, spare, marker]
  unless (MachineWritableSwap.schedule? ready source target).isSome do
    throw (IO.userError "lost a constant call crossing two independent markers")
  let pre := [call, seed, alias]
  for us in [pre, pre ++ [spare], pre ++ [spare, marker]] do
    unless (MachineCalleeFrame.check? ready us src fn).isSome do
      throw (IO.userError "rejected isolated supplier")
  let overwrite : LinkedUnit := (marker.id, marker.stmt,
    {marker.env with vars := ("marker", src) :: marker.env.vars})
  if (MachineCalleeFrame.check? ready (pre ++ [overwrite]) src fn).isSome then
    throw (IO.userError "missed shadowed destination")

public def main : IO Unit := do
  exercise false
  exercise true
  mixed

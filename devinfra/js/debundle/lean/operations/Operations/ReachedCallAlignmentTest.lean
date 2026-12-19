module

import Operations.CorpusBatchFixture
import Operations.ReachedCallAlignment
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations ReachedCallAlignment

/-- At the actual common prefix, check the local counter cell and dispatch, then
try the adjacent swap one step earlier, where the snapshot still reads it. -/
private def earlier (pair : CheckedProbePair p q) (file : String) : Except String Unit := do
  let [seed, hoist, snap, marker, call] := AlignedScalarRows.sourceRows pair | throw "expected five rows"
  let .ok () reached := Machine.runUnits 128 [seed, hoist] pair.before.ready | throw "stopped before snapshot"
  let .decl .const _ (.var counter) := snap.stmt | throw "expected snapshot of counter"
  let some cell := snap.env.vars.lookup counter | throw "missing counter"
  let .decl .const _ (.call (.var callee) []) := call.stmt | throw "expected direct call"
  let some binding := call.env.vars.lookup callee | throw "missing callee"
  let some (.obj fn) := (reached.cellAt binding).bind (·.value) | throw "expected function"
  let some obj := reached.objAt fn | throw "missing object"
  let some (.closure code closed _) := obj.code | throw "expected local closure"
  let reader := file == "capture.mjs"
  let writer := file == "write.mjs"
  let initial : Float := if reader then 3 else 0
  unless obj.proxy.isNone && code.free.eraseDups == (if reader || writer then [counter] else []) &&
      (!(reader || writer) || closed.vars.lookup counter == some cell) &&
      reached.cellAt cell == some ⟨some (.num initial), true⟩ do throw "unexpected live capture"
  let across := ConstantCallPlacement.exchanged? reached [snap,call] [call,snap]
  unless across.isSome == !writer do throw "wrong reached call/snapshot result"
  if writer then
    let .decl .const dest _ := snap.stmt | throw "expected lexical snapshot"
    let some observed := snap.env.vars.lookup dest | throw "missing snapshot"
    for run in [runUnits 128, Machine.runUnits 128] do
      let .ok () first := run [snap,call] reached | throw "snapshot-first stopped"
      let .ok () last := run [call,snap] reached | throw "call-first stopped"
      unless (first.cellAt observed).bind (·.value) == some (.num 0) &&
          (last.cellAt observed).bind (·.value) == some (.num 1) do throw "missing changed snapshot"
  -- Even the two individually safe swaps for the reader are not one saved exchange.
  unless (ConstantCallPlacement.exchanged? pair.before.ready (OrderedMachine.activeRows [seed,hoist,snap,marker,call])
      (OrderedMachine.activeRows [seed,hoist,call,snap,marker])).isNone do throw "unexpected two-swap receipt"

private def run (root : System.FilePath) (file : String) : IO Unit := do
  let (s, batch) ← CorpusBatchFixture.load root file "safe.yaml" [.ecmascript]
  let out ← IO.ofExcept ((s.apply batch []).mapError (·.reason))
  let pair ← IO.ofExcept (checkProbePair s.installed out.layout.installed)
  unless AlignedScalarRows.source pair == [0,1,2,3,4] && AlignedScalarRows.target pair == [0,1,2,4,3] do
    throw (IO.userError "wrong linked target")
  let prepared ← IO.ofExcept (prepare pair)
  let source ← IO.ofExcept (ScalarStartup.source s.installed out.startupDisplay 128)
  let _transfer (law : FullLaw) := (prepared.close (ps := [.ecmascript]) law).exactLayout.startup source
    ((prepared.close (ps := [.ecmascript]) law).checkpoint _ _ _)
  IO.ofExcept (earlier pair file)
  if file == "write.mjs" then
    let (s, crossed) ← CorpusBatchFixture.load root file "unsafe.yaml" [.ecmascript]
    let .error why := s.apply crossed [] | throw (IO.userError "unsafe writer installed")
    unless why.scheduleFailure.isSome do throw (IO.userError why.reason)
  IO.println s!"{file}: checked original start, linked marker target and earlier snapshot cut"

public def main (args : List String) : IO Unit := do
  let [root] := args | throw (IO.userError "expected captures_startup fixture")
  for file in ["constant.mjs", "capture.mjs", "write.mjs"] do run root file

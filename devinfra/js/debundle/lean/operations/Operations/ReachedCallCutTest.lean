module

import Operations.Graph
import Operations.ReachedCallCut
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def check (path : String) (writes : Bool) : IO Unit := do
  let src ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile path))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" src.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [.ecmascript] entry.name input)
  let l ← IO.ofExcept (checkLink graph.installed)
  let [seed, hoist, snapshot, marker, answer] := unitsOf l.linked
    | throw (IO.userError "expected five source occurrences")
  -- The saved prefix checks the counter initialization and snapshot for
  -- every fuel, independently of the concrete cut used in the alias control.
  let left := [seed, hoist, snapshot, marker, answer]
  let right := [seed, hoist, snapshot, answer, marker]
  let some ⟨whole⟩ := ConstantCallPlacement.exchanged? l.ready (OrderedMachine.activeRows left)
      (OrderedMachine.activeRows right) | throw (IO.userError "lost the full prefix exchange")
  let .isTrue root := decEq l.ready.region 0 | throw (IO.userError "expected linked root")
  let .isTrue start := decEq (OrderedMachine.sameStart left right) true | throw (IO.userError "different start")
  have _schedule := ReachedCallCut.full (a := seed) (us := [hoist,snapshot,marker,answer])
    (b := seed) (vs := [hoist,snapshot,answer,marker]) root whole start
  let pre := [seed, hoist, snapshot]
  let .ok () cut := Machine.runUnits 128 pre l.ready | throw (IO.userError "unreached call")
  let .ok () ecut := runUnits 128 pre l.ready | throw (IO.userError "unreached evaluator cut")
  let some ⟨_⟩ := StateMatch.probe ecut cut | throw (IO.userError "different reached stores")
  let some ⟨cert⟩ := ConstantCallPlacement.exchanged? cut [marker,answer] [answer,marker]
    | throw (IO.userError "lost the call across its independent marker")
  let .isTrue ab := decEq (OrderedMachine.pureStart [marker,answer]) true | throw (IO.userError "marker start")
  let .isTrue ba := decEq (OrderedMachine.pureStart [answer,marker]) true | throw (IO.userError "call start")
  have _both := fun fuel => ReachedCallCut.pair cert ab ba (w := World.probe) (d := []) rfl fuel

  -- These two callees share the same free name. Reading its value in the
  -- snapshot commutes with the reached reader, but not with the writer.
  let .ok () earlier := Machine.runUnits 128 [seed,hoist] l.ready | throw (IO.userError "unreached snapshot")
  let across := ConstantCallPlacement.exchanged? earlier [snapshot,answer] [answer,snapshot]
  if writes then
    if across.isSome then throw (IO.userError "crossed a snapshot of the captured write")
  else
    let some ⟨reader⟩ := across | throw (IO.userError "blocked two readers of the live capture")
    let .isTrue sa := decEq (OrderedMachine.pureStart [snapshot,answer]) true | throw (IO.userError "snapshot start")
    let .isTrue as_ := decEq (OrderedMachine.pureStart [answer,snapshot]) true | throw (IO.userError "reader start")
    have _readers := fun fuel => ReachedCallCut.pair reader sa as_ (w := World.probe) (d := []) rfl fuel
    return

  -- Keep the closure, body and result fixed. Redirect only the marker's
  -- destination into the live captured counter. Both executions complete.
  let .decl _ calls _ := seed.stmt | throw (IO.userError "missing counter")
  let some cell := seed.env.vars.lookup calls | throw (IO.userError "missing counter cell")
  let .decl .const name _ := marker.stmt | throw (IO.userError "missing marker")
  let alias : LinkedUnit := (marker.id, marker.stmt, {marker.env with vars := (name,cell) :: marker.env.vars})
  if (ConstantCallPlacement.exchanged? cut [alias,answer] [answer,alias]).isSome then
    throw (IO.userError "crossed a captured write")
  for run in [runUnits 128, Machine.runUnits 128] do
    let .ok () first := run [alias,answer] cut | throw (IO.userError "marker-first refused")
    let .ok () last := run [answer,alias] cut | throw (IO.userError "call-first refused")
    unless (first.cellAt cell).bind Binding.value == some (.num 2) &&
        (last.cellAt cell).bind Binding.value == some (.num 1) do
      throw (IO.userError "expected the two different captured counter values")


public def main (args : List String) : IO Unit := do
  let [reader, writer] := args | throw (IO.userError "expected captured reader and writer fixtures")
  check reader false
  check writer true

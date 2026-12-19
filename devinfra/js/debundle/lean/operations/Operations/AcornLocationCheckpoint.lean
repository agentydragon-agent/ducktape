module

import Operations.Graph
import Operations.ScalarStartup
import EsmSplit.ModuleFiles

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def view (cell : Addr) (r : Res w Unit) : String := Id.run do
  let state (tag : String) (s : State w) :=
    let position := match (s.cellAt cell).bind Binding.value with
      | some (.obj a) => s!"obj({a.region},{a.index})"
      | some .undef => "undefined"
      | none => "absent"
      | _ => "other"
    s!"{tag}; region={s.region}; Position={position}; jobs={s.jobs.size}"
  match r with
  | .fuel => return "fuel"
  | .violated p => return "violated: " ++ p
  | .ok () s => return state "ok" s
  | .throw _ s => return state "throw" s
  | .unknown why s => return state ("unknown " ++ why.message) s

/-- Find the first non-fuel bound up to hi. Each row gets the original
budget; checking more rows is not a license to give them extra fuel. -/
private def threshold (run : Nat → Res w Unit) (hi : Nat) : Nat := Id.run do
  let mut lo := 0
  let mut endAt := hi+1
  for _ in [:hi+1] do
    if lo >= endAt then break
    let n := (lo+endAt)/2
    if run n matches .fuel then lo := n+1 else endAt := n
  return lo

private def exercise (p q : Program) (pair : CheckedProbePair p q) (host : World) : IO Unit := do
  let w := HostPremises.ecmascript.specialize host
  let ⟨_admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
    (HostPremises.ecmascript.satisfied_specialize host) [.ecmascript])
  let l := pair.before.forWorld w []
  let r := pair.after.forWorld w []
  let ls := unitsOf l.linked
  let rs := unitsOf r.linked
  let moved := [22,23,35,36,37,38]
  unless ls.map (·.id) == List.range ls.length &&
      rs.map (·.id) == moved ++ ((List.range ls.length).filter fun i => !moved.contains i) do
    throw (IO.userError s!"unexpected linked orders: {ls.length}, {(rs.take 39).map (·.id)}")
  let some cell := (ls.find? (·.id == 35)).bind (·.env.vars.lookup "Position") |
    throw (IO.userError "no Position cell")
  unless (rs.find? (·.id == 35)).bind (·.env.vars.lookup "Position") == some cell do
    throw (IO.userError "redirected Position")
  let left := fun n => Machine.runUnits n (ls.take 39) l.ready
  let right := fun n => Machine.runUnits n (rs.take 39) r.ready
  let high := 8192
  let a := threshold left high
  let b := threshold right high
  IO.println s!"linked {ls.length} rows; prefix non-fuel bounds {a}/{b}"
  for n in [min a b, max a b, high] do
    IO.println s!"{n}: prefix {view cell (left n)} | {view cell (right n)}"
    IO.println s!"{n}: full {view cell (beforeJobs w [] n p)} | {view cell (beforeJobs w [] n q)}"

public def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "expected Acorn bundle")
  let parsed ← EsmSplit.ModuleFiles.loadModule path
  let entry := "entry.mjs"
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program parsed.writtenImports parsed.constructorOffsets)
  let ps := [HostPromise.ecmascript]
  let input ← IO.ofExcept (({absentKeys := HostPromise.importMetaAbsentKeys ps} : GraphInput).push file)
  let state ← IO.ofExcept (GraphState.init ps entry (input.finishLowering entry))
  let ws := "whitespace.mjs"
  let loc := "location.mjs"
  let moved := [⟨entry,ws,[22,23],.exact []⟩, ⟨entry,loc,[35,36,37,38],.exact [ws]⟩]
  let c ← IO.ofExcept ((state.observeBeforeMotion [] moved [(entry,[ws,loc])] .checked false).mapError (·.reason))
  exercise state.installed c.candidate c.pair World.probe
  exercise state.installed c.candidate c.pair ECMAScriptStartup.world

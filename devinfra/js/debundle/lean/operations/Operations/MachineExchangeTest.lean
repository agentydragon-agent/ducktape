module

import Operations.StartupTransfer
import EsmSplit.CoreJS.Runtime.ECMAScript.Startup
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def delivery {p : Program} {w : World} {d : Display}
    (link : CheckedLink p w d) (units : List LinkedUnit) (before answer : Float) : IO Unit := do
  let cells ← IO.ofExcept (EntryExports.resolve p.entry link.linked)
  let some live := cells.lookup "live" | throw (IO.userError "missing live")
  let some result := cells.lookup "result" | throw (IO.userError "missing result")
  let .ok () first := Machine.runUnits true 256 (units.take 1) link.ready
    | throw (IO.userError "failed to start the async function")
  let .ok (.obj promise) _ := readCell result first | throw (IO.userError "missing async result")
  unless SuspendExchange.waiting first result promise false do
    throw (IO.userError "no pending activation before the exchange")
  let .ok () paused := Machine.runUnits true 256 units link.ready
    | throw (IO.userError "failed to run the remaining initializers")
  unless SuspendExchange.waiting paused result promise false &&
      (paused.cellAt live).bind Binding.value == some (.num before) do
    throw (IO.userError "wrong pre-drain write or continuation")
  unless OrderedMachine.observed cells live result promise (.num answer) (.num answer)
      (Machine.drainJobs 256 256 paused) do
    throw (IO.userError "wrong resumed write or promise settlement")

public def main (args : List String) : IO Unit := do
  let [file, mode] := args | throw (IO.userError "expected an entry and mode")
  let parsed ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile file))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [.ecmascript] entry.name input)
  let selected := if mode == "alias" then [3, 5] else [2, 5]
  let move := Operation.move ⟨entry.name, "values.mjs", selected, .exact [entry.name]⟩
  let world := HostPremises.ecmascript.specialize ECMAScriptStartup.world
  let checked (p : Program) : Except String (CheckedLink p world []) :=
    (checkLink p).map (·.forWorld world [])
  let left ← IO.ofExcept (checked graph.installed)
  let us := OrderedMachine.active left
  if mode == "alias" then
    let [start, seed, spare, alias] := us | throw (IO.userError "unexpected alias schedule")
    let moved := [start, seed, alias, spare]
    let next ← IO.ofExcept ((graph.apply move []).mapError (·.reason))
    let right ← IO.ofExcept (checked next.layout.installed)
    let vs := OrderedMachine.active right
    unless vs.map (·.id) == moved.map (·.id) && next.layout.strength == .allOutcomes do
      throw (IO.userError "missing the requested alias/literal exchange")
    if (MachineExchange.check? us vs).isSome then
      throw (IO.userError "universal machine check accepted a conditional alias read")
    if (SuspendExchange.check graph.installed next.layout.installed 4 248).isOk then
      throw (IO.userError "legacy transfer unexpectedly accepted the alias exchange")
    let some _ := MachineExchange.checkReached? us vs 248 left.ready
      | throw (IO.userError "reached-state alias proof was unavailable")
    let some _ := transferSchedule [.ecmascript] left right 248
      | throw (IO.userError "startup transfer did not use the reached-state fallback")
    delivery left us 0 39
    delivery right vs 0 39

    let some source := alias.2.vars.lookup "seed"
      | throw (IO.userError "alias source capture was missing")
    let some decoy := spare.2.vars.lookup "spare"
      | throw (IO.userError "spare cell was missing")
    let wrongAlias : LinkedUnit := match alias with
      | (id, stmt, env) =>
        (id, stmt, {env with vars := env.vars.map fun (name, cell) =>
          (name, if name == "seed" then decoy else cell)})
    let wrongMoved := [start, seed, wrongAlias, spare]
    if (MachineExchange.checkReached? us wrongMoved 248 left.ready).isSome then
      throw (IO.userError "reached-state proof accepted a changed source capture")

    let tdzSource := [start, alias, seed, spare]
    let tdzTarget := [start, seed, alias, spare]
    if (MachineExchange.checkReached? tdzSource tdzTarget 248 left.ready).isSome then
      throw (IO.userError "reached-state proof crossed the source initializer")

    let missingCells := left.ready.cells.modify source.region (fun row => row.extract 0 source.index)
    let missingSource := {left.ready with cells := missingCells}
    if (MachineExchange.checkReached? us moved 248 missingSource).isSome then
      throw (IO.userError "reached-state proof accepted a missing source cell")

    let (spareId, _, spareEnv) := spare
    let interfering : LinkedUnit :=
      (spareId, .decl .const "spare" (.call (.var "mark") []), spareEnv)
    let interferingSource := [start, seed, interfering, alias]
    let interferingTarget := [start, seed, alias, interfering]
    if (MachineExchange.checkReached? interferingSource interferingTarget 248 left.ready).isSome then
      throw (IO.userError "reached-state proof crossed an effectful initializer")
    return
  let [start, a, b, c, last] := us | throw (IO.userError "unexpected active schedule")
  let moved := [start, c, a, b, last]
  if mode == "writes" then
    delivery left us 5 47
    delivery left moved 30 72
    if (MachineExchange.check? us moved).isSome then
      throw (IO.userError "exchanged conflicting writes")
    let .error refusal := graph.apply move [] | throw (IO.userError "accepted reordered calls")
    unless refusal.scheduleFailure.isSome do throw (IO.userError refusal.reason)
  else
    let next ← IO.ofExcept ((graph.apply move []).mapError (·.reason))
    let right ← IO.ofExcept (checked next.layout.installed)
    let vs := OrderedMachine.active right
    unless vs.map (·.id) == moved.map (·.id) && next.layout.strength == .allOutcomes do
      throw (IO.userError "missing the two requested exchanges")
    let some _ := MachineExchange.check? us vs | throw (IO.userError "no direct machine proof")
    let some _ := transferSchedule [.ecmascript] left right 248
      | throw (IO.userError "production schedule transfer failed")
    delivery left us 0 42
    delivery right vs 0 42

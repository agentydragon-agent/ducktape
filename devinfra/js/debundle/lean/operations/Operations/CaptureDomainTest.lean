module

import Operations.CaptureDomain
import Operations.ScalarStartup
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def original : IO GraphState := do
  let source := "const table = Object.defineProperty; const key = true; const alias = table; export const pair = [key, alias];"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [.ecmascript] "entry.mjs" input)

private def stopped (w : World) (ref : HostRef) (prog : Program) (key pub : Addr) (moved : Bool) : IO Unit := do
  for run in [runProgram w [], Machine.runProgram w []] do
    let .unknown (.unansweredHostRef hit) s := run 128 prog | throw (IO.userError "expected unanswered read")
    let expected : Option Val := if moved then some (.bool true) else none
    unless hit == ref && s.region == 1 && s.cellAt key == some ⟨expected,false⟩ &&
        s.cellAt pub == some ⟨none,false⟩ && s.out.isEmpty && s.jobs.isEmpty && s.world.handed.isEmpty do
      throw (IO.userError "wrong stopped state")

public def main : IO Unit := do
  let entry := "entry.mjs"
  let start ← original
  let t ← IO.ofExcept ((start.apply (.move ⟨entry,"table.mjs",[0],.exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((t.apply (.move ⟨entry,"key.mjs",[1],.exact []⟩) []).mapError (·.reason))
  let moves := [⟨entry,"alias.mjs",[2],.exact ["table.mjs"]⟩]
  let plain ← IO.ofExcept ((s.inspectBatch [] moves [] .checked false).mapError (·.reason))
  let kept ← IO.ofExcept ((s.inspectBatch [] moves [] .checked true).mapError (·.reason))
  let .ok .allOutcomes := plain.resume.get | throw (IO.userError "original plain did not win")
  let .error "conflicting schedule" := CommonValidator.check plain.pair | throw (IO.userError "common plain")
  let _ ← IO.ofExcept (CommonValidator.check kept.pair)
  let ⟨_eval, checkpoint⟩ ← IO.ofExcept (CaptureDomain.admitted plain.pair [.ecmascript])
  have _both := fun w hw d n => MachineCheckpoint.transfer (checkpoint w hw d n)
  let bindingsOnly := ({refs := [(.binding "Object",.identity IntrinsicName.object)]} : HostPremises).specialize World.probe
  let before := unitsOf plain.pair.before.linked
  let some key := (before.find? (·.id == 1)).bind (·.env.vars.lookup "key") | throw (IO.userError "missing key")
  let some pub := (← IO.ofExcept (EntryExports.resolve entry plain.pair.before.linked)).lookup "pair" |
    throw (IO.userError "missing original export")
  for (prog,moved) in [(s.installed,false),(plain.candidate,true),(kept.candidate,false)] do
    let linked ← IO.ofExcept (checkLink prog)
    let rows := unitsOf linked.linked
    unless rows.map (·.id) == (if moved then [1,0,2,3] else [0,1,2,3]) &&
        (rows.find? (·.id == 1)).bind (·.env.vars.lookup "key") == some key &&
        (← IO.ofExcept (EntryExports.resolve entry linked.linked)).lookup "pair" == some pub do
      throw (IO.userError "wrong order or redirected cell")
    stopped World.probe (.binding "Object") prog key pub moved
    stopped bindingsOnly (.property IntrinsicName.object "defineProperty") prog key pub moved
    for run in [runProgram ScalarStartup.world [], Machine.runProgram ScalarStartup.world []] do
      let .ok () final := run 128 prog | throw (IO.userError "startup")
      let some (.obj a) := (final.cellAt pub).bind Binding.value | throw (IO.userError "uninitialized pair")
      let some arr := final.objAt a | throw (IO.userError "missing pair array")
      unless arr.props.lookup (.str "0") == some (.data (.bool true) true true true) &&
          arr.props.lookup (.str "1") == some (.data (.host Object.definePropertyHandle) true true true) do
        throw (IO.userError "different published pair")
  let initialized := fun (r : Res World.probe Unit) => match r with
    | .unknown _ state => (state.cellAt key).bind Binding.value == some (.bool true)
    | _ => false
  let some ⟨_impossible⟩ := CaptureDomain.refutes initialized s.installed plain.candidate [] 128 |
    throw (IO.userError "missing unconditional counterexample")

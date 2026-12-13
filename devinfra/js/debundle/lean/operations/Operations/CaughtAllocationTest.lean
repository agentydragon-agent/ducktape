module

import Operations.Graph
import EsmSplit.CoreJS.CaughtAllocation
import EsmSplit.CoreJS.LinkedBehavior
import EsmSplit.CoreJS.Run
import EsmSplit.CoreJS.StateMatch
import NativeJs.Input

open CoreJS EsmSplit.Approaches.Operations

private def source :=
  "(() => { let n = 0; try { throw n; } catch (e) { return e; } })(); " ++
  "const catalog = { active: { label: \"ready\" } }; " ++
  "const labels = [catalog.active.label]; export { labels };"

public def main : IO Unit := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let state ← IO.ofExcept (GraphState.init [] file.name input)
  let moved ← IO.ofExcept ((state.apply (.move ⟨file.name, "early.mjs", [1, 2], .exact []⟩) []).mapError (·.reason))
  let linked := (← IO.ofExcept state.originalLink).link
  let call :: record :: labels :: _ := unitsOf linked.linked | throw (IO.userError "missing linked units")
  unless (CaughtAllocation.check? linked.ready [] call record).isSome do
    throw (IO.userError "call/record proof missing")
  unless (CaughtAllocation.check? linked.ready [record] call labels).isSome do
    throw (IO.userError "call/labels proof missing")
  let mut first := none
  for n in List.range 65 do
    match runProgram World.probe [] n state.installed, runProgram World.probe [] n moved.layout.installed with
    | .fuel, .fuel => if first.isSome then throw (IO.userError s!"fuel exhausted again at {n}")
    | .ok () a, .ok () b =>
      if first.isNone then
        IO.println s!"first normal {n}, cells {a.cells.map (·.size)}, heap {a.heap.map (·.size)}"
        first := some n
      unless (StateMatch.probe a b).isSome do throw (IO.userError s!"states differ at {n}")
    | _, _ => throw (IO.userError s!"unexpected outcome at {n}")
  unless first.isSome do throw (IO.userError "no normal run")

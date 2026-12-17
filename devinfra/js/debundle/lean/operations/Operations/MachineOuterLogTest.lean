module

import Operations.Graph
import Operations.MachineOuterLog
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink EsmSplit.Approaches.Operations
open EsmSplit.Approaches.Operations.MachineOuter

private def observe {p : Program} (l : CheckedLink p World.probe []) : IO Lean.Json := do
  let cells ← IO.ofExcept (EntryExports.resolve p.entry l.linked)
  let some live := cells.lookup "live" | throw (IO.userError "missing live export")
  let some result := cells.lookup "result" | throw (IO.userError "missing result export")
  let rows := executableUnits l
  let .isTrue scope := (inferInstance : Decidable (OrderedMachine.compatible rows (OrderedMachine.active l) = true))
    | throw (IO.userError "unsupported captured scope")
  let read := fun n => collect Machine.call 100 n rows l.ready
  if (read 4).isSome || (collect Machine.call 10 1 rows l.ready).isSome then
    throw (IO.userError "accepted a missing row or an exhausted call")
  match seen : collect Machine.call 100 2 (executableUnits l) l.ready with
  | none => throw (IO.userError "lost the prefix before use")
  | some (log, t) =>
    have _cursor := collect_observe (by decide) seen
    have _production := collect_machine (by decide) seen scope
    let [(first, start)] := log | throw (IO.userError "expected only invoke")
    let [(a, _), (b, later)] := requests Machine.call 100 l | throw (IO.userError "missing request")
    let [(last, _)] := requestsFrom Machine.call 100 (rows.drop 2) t | throw (IO.userError "lost suffix")
    unless a.id == first.id && first.rest.map LinkedUnit.id == (rows.drop 1).map LinkedUnit.id && first.spare == 90 &&
        b.id == last.id && b.rest.isEmpty && b.spare == 90 && start.jobs.isEmpty &&
        t.jobs.size == 1 && later.jobs == t.jobs && (t.cellAt live).bind (·.value) == some (.num 4) do
      throw (IO.userError "wrong continuation or callback state")
    match beforeJobs World.probe [] 100 p, Machine.runProgram World.probe [] 100 p with
    | .ok () paused, .ok () final =>
      let some ([(_, _), (_, _)], done) := read 3 | throw (IO.userError "missing successful reply")
      let .ok (.num value) _ := readCell result done | throw (IO.userError "missing synchronous result")
      let .ok (.num resumed) _ := readCell live final | throw (IO.userError "missing resumed write")
      unless done.jobs == t.jobs && paused.jobs == t.jobs && final.jobs.isEmpty do
        throw (IO.userError "wrong FIFO checkpoint")
      return Lean.toJson [value, resumed]
    | .throw e paused, .throw (.num reason) final =>
      unless (read 3).isNone && e == .num reason && final.jobs == t.jobs && paused.jobs == t.jobs &&
          final.cellAt result == some ⟨none, false⟩ do
        throw (IO.userError "logged a throwing reply as completed or drained after throw")
      return Lean.toJson [reason]
    | _, _ => throw (IO.userError "unexpected machine stop")

public def main (args : List String) : IO Unit := do
  let [source] := args | throw (IO.userError "expected module source")
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let state ← IO.ofExcept (GraphState.init [] file.name input)
  let op := Operation.move ⟨state.entry, "invoke.mjs", [0], .exact []⟩
  match accepted : applyAll (·.apply · []) state [op] with
  | .error why => throw (IO.userError (toString why))
  | .ok moved =>
    let .isTrue ordered := (inferInstance : Decidable ((moved.layout.proof matches .ordered _) = true))
      | throw (IO.userError "missing ordered evidence")
    let l ← IO.ofExcept (checkLink state.installed)
    let r ← IO.ofExcept (checkLink moved.layout.installed)
    have _logs := collect_ordered (l := l) (dispatch := Machine.call) (fuel := 100)
      (GraphState.applyAll_orderedLinks accepted ordered) r
    let left ← observe l
    let right ← observe r
    unless left == right do throw (IO.userError "move changed the observation")
    IO.println left.compress

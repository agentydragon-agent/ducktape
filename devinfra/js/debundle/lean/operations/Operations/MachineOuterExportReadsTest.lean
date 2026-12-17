module

import Operations.MachineOuterExportReads
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior CoreJS.LinkedBehavior.JobObservation
open EsmSplit.Approaches.Operations EsmSplit.Approaches.Operations.MachineOuter

/-- The callback has already queued its continuation when the caller throws. -/
private def raiseAfterCall (n : Nat) : Call World.probe := fun f this args => do
  let _ ← Machine.call n f this args
  throwVal (.num 41)

private def exercise {p : Program} (l : CheckedLink p World.probe []) (live twin : Addr) : IO Unit := do
  let read := fun point dispatch addr => readExport l point dispatch 128 p.entry "now" addr
  let some (.ok (), .ok (.num 4) paused) := read .beforeDrain Machine.call live
    | throw (IO.userError "lost the synchronous write")
  let [.reaction _ none (some _) _] := paused.jobs.toList
    | throw (IO.userError "expected one suspended await")
  let .ok (.num 4) _ := readCell twin paused | throw (IO.userError "control value differs")
  if live == twin || (read .beforeDrain Machine.call twin).isSome then
    throw (IO.userError "accepted the equal-valued cell at the wrong address")
  let some (.ok (), .ok (.num 9) final) := read .completed Machine.call live
    | throw (IO.userError "missed the resumed write")
  unless final.jobs.isEmpty do throw (IO.userError "pending work after the checkpoint")
  for point in [Checkpoint.beforeDrain, .completed] do
    let some (.error (.num 41), .ok (.num 4) raised) := read point raiseAfterCall live
      | throw (IO.userError "the throw lost a write or ran the continuation")
    unless raised.jobs == paused.jobs do throw (IO.userError "the throw changed the queue")
    if (readExport l point Machine.call 1 p.entry "now" live).isSome then
      throw (IO.userError "fuel exhaustion produced an export read")
    let stop : Nat → Call World.probe := fun _ _ _ _ => unknown "no host reply"
    if (read point stop live).isSome then throw (IO.userError "a stopped call produced an export read")

private def movedSum (body : String) : IO Unit := do
  let source := "function sum(a, b) { return a + b; } " ++ body
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let graph ← IO.ofExcept (GraphState.init [] file.name input)
  let move : MoveOperation := ⟨graph.entry, "math.mjs", [0], .exact []⟩
  let next ← IO.ofExcept ((graph.apply (.batch [move] []) []).mapError (·.reason))
  let .ordered saved := next.layout.proof | throw (IO.userError "missing ordered layout")
  let .isTrue strength := (inferInstance : Decidable (next.layout.strength = .allOutcomes))
    | throw (IO.userError "missing placement strength")
  let .isTrue empty := (inferInstance : Decidable (next.promises = []))
    | throw (IO.userError "unexpected promises")
  have admitted : HostPromise.Worlds next.promises World.probe := by simp [empty, HostPromise.Worlds]
  let (pair, _) ← IO.ofExcept (next.checkSavedStartup admitted strength)
  let ⟨_⟩ ← IO.ofExcept (MachineOuter.check saved.links pair)
  let cells ← IO.ofExcept (EntryExports.resolve file.name pair.before.linked)
  let some addr := cells.lookup "result" | throw (IO.userError "missing result")
  for value in [MachineOuter.readExport pair.before .completed Machine.call 128 file.name "result" addr,
                MachineOuter.readExport pair.after .completed Machine.call 128 file.name "result" addr] do
    let some (.ok (), .ok (.num 42) _) := value | throw (IO.userError "lost the call result")

public def main : IO Unit := do
  movedSum "const seed = 40; export const result = sum(seed, 2);"
  movedSum "let seed = 39; export const result = sum(seed = seed + 1, seed - 38);"
  if MachineOuter.supported (.expr (.call (.var "sum") [.var "seed", .prim .awaitValue [.num 2]])) then
    throw (IO.userError "accepted an argument that can expose the saved scope")
  let source := "function invoke(work) { return work(); } " ++
    "let live = 0; export { live as now }; export const twin = 4; " ++
    "async function update() { live = 4; await 0; live = 9; } export const result = invoke(update);"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  match initialized : GraphState.init [] file.name input with
  | .error why => throw (IO.userError why)
  | .ok graph =>
    let move : MoveOperation := ⟨graph.entry, "invoke.mjs", [0], .exact []⟩
    let ops := [Operation.move move, .move {move with target := "stale.mjs"}]
    let step := leveled (fun s : GraphState => s.layout.strength) (·.apply · [])
    match log : applyKeepGoing step (graph, #[]) ops with
    | ((next, levels), refused) =>
      unless acceptedNumbers ops.length refused == [1] && levels.size == 1 do
        throw (IO.userError "expected only the first move to survive")
      let .isTrue ordered := (inferInstance : Decidable ((next.layout.proof matches .ordered _) = true))
        | throw (IO.userError "missing ordered evidence")
      let pair ← IO.ofExcept (checkProbePair graph.installed next.layout.installed)
      let ⟨ready⟩ ← IO.ofExcept (MachineOuter.check (GraphState.applyKeepGoing_orderedLinks log ordered) pair)
      match found : graph.before.modules.find? (·.name == file.name) with
      | none => throw (IO.userError "missing source module")
      | some m =>
        match resolved : EntryExports.resolve m.name pair.before.linked with
        | .error why => throw (IO.userError why)
        | .ok cells =>
          let some live := cells.lookup "now" | throw (IO.userError "missing live alias")
          let some twin := cells.lookup "twin" | throw (IO.userError "missing control")
          have _same := MachineOuter.applyKeepGoing_exportReads initialized log ordered ready
            (List.mem_of_find?_eq_some found) (probe := pair.before) resolved pair.before pair.after
          exercise pair.before live twin
          exercise pair.after live twin

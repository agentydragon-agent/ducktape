module

import Operations.BatchSelection
import Operations.ScalarStartup
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private abbrev admitted := HostPremises.ecmascript.specialize World.probe

private instance : DecidableEq admitted.σ := inferInstanceAs (DecidableEq Unit)

/-- Compare the installed inputs themselves. Both interpreters receive the same
per-unit budget in every ordering. The host with no WeakMap answer is a control
for the common validator's unconditional checkpoint, not an ECMAScript world. -/
private def executions (original source plain kept : Program) : IO Unit := do
  let links ← [original,source,plain,kept].mapM (fun p => IO.ofExcept ((checkLink p).map (·.linked)))
  let rows := links.map unitsOf
  unless rows.map (·.map (·.id)) == [[0,1,2,3],[0,1,2,3],[1,0,2,3],[0,1,2,3]] do
    throw (IO.userError "wrong occurrence orders")
  let keyCells := rows.map fun us => (us.find? (·.id == 1)).bind (·.env.vars.lookup "key")
  let some key := keyCells.head?.join | throw (IO.userError "missing source key cell")
  unless keyCells.all (· == some key) do throw (IO.userError "redirected key cell")
  let pubs ← links.mapM fun l => IO.ofExcept (EntryExports.resolve "entry.mjs" l)
  let some pair := pubs.head?.bind (·.lookup "pair") | throw (IO.userError "missing original export")
  unless pubs.all (fun pub => pub.lookup "pair" == some pair) do throw (IO.userError "redirected pair")
  for (p,moved) in [(original,false),(source,false),(plain,true),(kept,false)] do
    -- At the first recursive stop and at generous fuel the state in region 1
    -- differs only in private work already performed by the key row.
    for (run,n) in [(runProgram World.probe [],4),(runProgram World.probe [],128),
        (Machine.runProgram World.probe [],128)] do
      let .unknown (.unansweredHostRef (.binding "WeakMap")) t := run n p |
        throw (IO.userError "expected WeakMap lookup to stop")
      let expected : Option Val := if moved then some (.obj ⟨2,0⟩) else none
      unless t.region == 1 && t.cellAt key == some ⟨expected,false⟩ &&
          t.cellAt pair == some ⟨none,false⟩ && t.out.isEmpty && t.jobs.isEmpty && t.world.handed.isEmpty do
        throw (IO.userError "wrong stopped cells or host-visible effects")
    -- The machine can reach the host read before the key literal can finish.
    match moved, beforeJobs World.probe [] 5 p with
    | true, .fuel | false, .unknown (.unansweredHostRef (.binding "WeakMap")) _ => pure ()
    | _, _ => throw (IO.userError "wrong five-tick checkpoint")
    for run in [runProgram admitted [],Machine.runProgram admitted []] do
      let .ok () expected := run 128 original | throw (IO.userError "source did not finish")
      for n in (List.range 21 ++ [128]) do
        match run n original, run n p with
        | .fuel, .fuel => pure ()
        | .ok () a, .ok () b =>
          unless (StateMatch.state a b).isSome && (StateMatch.state b expected).isSome do
            throw (IO.userError s!"different admitted final state at {n}")
        | _, _ => throw (IO.userError s!"different admitted outcomes at {n}")
    -- Exercise the modeled ECMAScript startup host too. Follow the original
    -- export into the array; it must contain the key object and the table.
    for run in [runProgram ScalarStartup.world [],Machine.runProgram ScalarStartup.world []] do
      let .ok () t := run 128 p | throw (IO.userError "ECMAScript startup failed")
      let some (.obj addr) := (t.cellAt pair).bind Binding.value | throw (IO.userError "missing pair")
      let some obj := t.objAt addr | throw (IO.userError "missing pair array")
      unless (t.cellAt key).bind Binding.value == some (.obj ⟨2,0⟩) &&
          obj.props.lookup (.str "0") == some (.data (.obj ⟨2,0⟩) true true true) &&
          obj.props.lookup (.str "1") == some (.data (.obj ⟨1,1⟩) true true true) do
        throw (IO.userError "wrong original pair payload")

private def check (blocked : Bool) : IO Unit := do
  let entry := "entry.mjs"
  let source := if blocked then
    "const table = new WeakMap([]); const key = new WeakMap([]); const barrier = new WeakMap([]); const alias = (new WeakMap([]), table); export const pair = [key, alias, barrier];"
    else "const table = new WeakMap([]); const key = { id: 7 }; const alias = table; export const pair = [key, alias];"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let start ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let table ← IO.ofExcept ((start.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  let moves : List MoveOperation := [⟨entry, "alias.mjs", [if blocked then 3 else 2], .exact ["table.mjs"]⟩]
  let p ← IO.ofExcept ((s.inspectBatch [] moves [] .checked false).mapError (·.reason))
  let k ← IO.ofExcept ((s.inspectBatch [] moves [] .checked true).mapError (·.reason))
  unless BatchSelection.retryGate .checked p k do throw (IO.userError "expected a changed evaluation order")
  -- No call to apply for the batch: inspected_decision identifies its actual result.
  match blocked, p.resume.get, k.resume.get, BatchSelection.decision .checked p k with
  | false, .ok .upToStop, .ok .allOutcomes, .ok (true, .allOutcomes) =>
    let requestRow := fun (program : Program) (name : String) =>
      (program.find name).map fun m => m.imports.map (·.source)
    unless requestRow s.installed entry == some ["table.mjs","key.mjs"] &&
        [p,k].all (fun a => requestRow a.program "alias.mjs" == some ["table.mjs"] &&
          requestRow a.program "table.mjs" == some [] && requestRow a.program "key.mjs" == some []) do
      throw (IO.userError "wrong source or generated requests")
    executions start.installed s.installed p.candidate k.candidate
    let requests := fun (a : BatchAttempt s) => (a.program.find entry).map fun m => (m.imports.map (·.source)).eraseDups
    unless requests p == some ["key.mjs", "alias.mjs"] &&
        requests k == some ["table.mjs", "key.mjs", "alias.mjs"] do
      throw (IO.userError "selected the wrong entry requests")
  | true, .error plain, .error kept, .error both =>
    let ids := fun (r : Refusal) => r.scheduleFailure.map fun failure => failure.namedUnits.map (·.id)
    unless ids plain == some [0, 1] && ids kept == some [2, 3] &&
        both.reason == plain.reason && (both.retainedFailure.map (·.reason)) == some kept.reason do
      throw (IO.userError "lost a motion refusal")
  | _, _, _, _ => throw (IO.userError s!"unexpected selection (blocked={blocked})")

public def main : IO Unit := do
  check false
  check true

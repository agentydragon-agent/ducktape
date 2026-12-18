module

import Operations.ScalarSchedule
import Operations.ScalarStartup
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles

/-- Hold the files, world and selected display fixed. Only change the machine
budget. Evaluation returns with exactly one reaction; its finite loop takes
more steps than the short budget allows. -/
private def suite (root : System.FilePath) : IO Unit := do
  let entry := "main.mjs"
  let source := "export let ticks = 0; async function count() { const n = await Promise.resolve(32); " ++
    "while (ticks < n) { ticks = ticks + 1; } } count();"
  let ast ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST entry ast.program (some ast.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  match initialized : GraphState.init [.ecmascript] entry input with
  | .error e => throw (IO.userError e)
  | .ok graph =>
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨entry, graph.checked.program.modules⟩
      graph.nodes source (some entry) id)
    let part : OutputPart := { programs, source, sourceNodes := file.nodes }
    let d := graph.startupDisplay
    let w := ScalarStartup.world
    let stage (label : String) (k : Nat) := certifyOutput [part] (root / label) (root / (label ++ "-work"))
      fun tree => pure do
        let ⟨physical⟩ ← GraphRealization.check input graph graph tree
        have applied : applyAll (·.apply · []) graph [] = .ok graph := applyAll_nil _ _
        let ⟨q, _, same⟩ ← (physical.strict initialized applied).output
        let pair ← checkProbePair graph.installed q
        let ⟨h⟩ ← ScalarSchedule.check pair
        let .ok () paused := beforeJobs w d k q | throw "expected normal entry evaluation"
        unless paused.jobs.size == 1 do throw "expected one queued reaction"
        let api ← EntryExports.resolve q.entry pair.after.linked
        let some cell := api.lookup "ticks" | throw "missing ticks"
        let .ok (.num 0) _ := readCell cell paused | throw "loop ran before drain"
        if k == 128 then
          let .fuel := Machine.drainJobs k k paused | throw "expected exhaustion inside the reaction"
          let .fuel := Machine.runProgram w d k q | throw "drain exhaustion did not reach runProgram"
        let src ← ScalarStartup.source graph.installed d k
        have _published := FixedLayout.published initialized applied physical
          (same ▸ h.exactLayout [.ecmascript]) src (same ▸ h.checkpoint w d k)
        let .ok () final := Machine.runProgram w d k q | throw "candidate failed after normal source drain"
        let .ok (.num 32) _ := readCell cell final | throw "reaction did not finish the loop"
        unless final.jobs.isEmpty do throw "reaction left pending work"
    let .error "machine drain exhausted" ← stage "short" 128 |
      throw (IO.userError "expected only the drain to exhaust")
    if ← (root / "short").pathExists then throw (IO.userError "exhausted drain was promoted")
    IO.ofExcept (← stage "enough" 2048)
    unless ← (root / "enough" / entry).pathExists do throw (IO.userError "normal drain was not promoted")

public def main : IO Unit := IO.FS.withTempDir suite

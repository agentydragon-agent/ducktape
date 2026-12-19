module

import Operations.OperationLog
import Operations.PreparedReadback
import Operations.MachineBeforeJobs
import Operations.ScalarStartup
import Operations.ScalarTree

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles

private def readTree (s : GraphState) (out : System.FilePath) : IO Readback := do
  let mut tree : Readback := {directory := out, files := {}, writtenImports := {}}
  for part in ← IO.ofExcept (ScalarTree.outputParts s) do
    let original ← IO.ofExcept (ESTree.OutputCheck.originalOf part.source part.renames
      (fun _ => ESTree.OutputCheck.parseOriginal part.source))
    for (name,planned) in part.programs.toList do
      let physical ← loadModule (out / name)
      let ast ← IO.ofExcept (ESTree.OutputCheck.compare original planned physical.program)
      let some imports := physical.writtenImports | throw (IO.userError "missing import report")
      tree := {tree with files := tree.files.insert name ast, writtenImports := tree.writtenImports.insert name imports}
  return tree

private def setupIds := (List.range 35).filter fun i => i != 22 && i != 23

private def exercise (pair : CheckedProbePair p q) : IO Unit := do
  let rows := OrderedMachine.scheduleRows pair
  let ls := unitsOf pair.before.linked
  let rs := unitsOf pair.after.linked
  unless ls.map (·.id) == List.range 446 && rs.map (·.id) == setupIds ++ [22,23] ++ List.range' 35 411 do
    throw (IO.userError "unexpected full source or output order")
  let some pos := (ls.find? (·.id == 35)).bind (·.env.vars.lookup "Position") | throw (IO.userError "missing Position")
  unless (rs.find? (·.id == 35)).bind (·.env.vars.lookup "Position") == some pos do
    throw (IO.userError "changed Position export")
  for (host,stops) in [(World.probe,true),(ECMAScriptStartup.world,false)] do
    let w := HostPremises.ecmascript.specialize host
    let ⟨_hw⟩ ← IO.ofExcept (HostPromise.admitObservations (HostPremises.ecmascript.satisfied_specialize host) [.ecmascript])
    for prog in [p,q] do
      match stops, beforeJobs w [] 2542 prog, Machine.runProgram w [] 2542 prog with
      | true, .unknown why s, .unknown why' t =>
        unless why.message == "host value %Object.hasOwn% is inspected" && why == why' &&
            s.region == 30 && t.region == 30 && (s.cellAt pos).bind Binding.value == some .undef &&
            t.cellAt pos == s.cellAt pos do throw (IO.userError "different stopped Position")
      | false, .ok () s, .ok () t =>
        unless (s.cellAt pos).bind Binding.value == some (.obj ⟨36,0⟩) && t.cellAt pos == s.cellAt pos do
          throw (IO.userError "missing initialized Position")
      | _, _, _ => throw (IO.userError "unexpected bounded control")
  let some ⟨ready⟩ := StateMatch.probe pair.before.ready pair.after.ready | throw (IO.userError "different ready states")
  let saved ← IO.ofExcept ((checkOrderedPlacement pair rows ready true).mapError (·.reason))
  let bad := (rows.before.units.zip rows.after.units).filter fun (a,b) => a.env != b.env && !OrderedMachine.supported a.stmt
  IO.println s!"active={rows.before.units.length}, unsupported changed scopes={bad.map (·.1.id)}, sameStart={OrderedMachine.sameStart ls rs}"
  let some ⟨machine⟩ := MachineFamily.orderedFor? [.ecmascript] pair saved | throw (IO.userError "missing ordered machine family")
  have _cut := machine.before
  have _runs : Machine.Suspending.Equivalent .allOutcomes (HostPromise.Worlds [.ecmascript]) p q :=
    fun w hw d n => MachineCheckpoint.transfer (machine.before w hw d n)
  IO.println "Machine checkpoint and complete result certified at every original bound."

public def main (args : List String) : IO Unit := do
  let [source,out,recipe] := args | throw (IO.userError "expected source, certified tree")
  let parsed ← loadModule source
  let entry := "entry.mjs"
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program parsed.writtenImports parsed.constructorOffsets)
  let ps := [HostPromise.ecmascript]
  let input ← IO.ofExcept (({absentKeys := HostPromise.importMetaAbsentKeys ps} : GraphInput).push file)
  let input := input.finishLowering entry
  let s ← IO.ofExcept (GraphState.init ps entry input)
  let log ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile recipe) >>= Operation.parseLog)
  let [.batch moves imports order] := log | throw (IO.userError "expected the single setup batch")
  match seen : s.inspectBatch [] moves imports order false with
  | .error why => throw (IO.userError why.reason)
  | .ok a =>
    let v := PreparedReadback.view s a.parts
    let tree ← readTree v out
    let ⟨e⟩ ← IO.ofExcept (PreparedReadback.check input s a.parts a.program tree)
    have readback := e.installed (GraphState.inspectBatch_checked seen).1
    match eq : reinstall (GraphRealization.decode input v tree) s.templates with
    | .error why => throw (IO.userError why)
    | .ok actual =>
      have same : actual = a.candidate := Except.ok.inj (eq.symm.trans readback)
      exercise (q := actual) (same.symm ▸ a.pair)

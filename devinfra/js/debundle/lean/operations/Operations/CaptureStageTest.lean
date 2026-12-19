module

import Operations.CorpusBatchFixture
import Operations.SelectorReadback
import Operations.PreparedReadback
import Operations.InstalledStartup
import Operations.PreparedCapturePlan
import Operations.ScalarStartup
import EsmSplit.ESTreeEmit
import EsmSplit.CoreJS.SyntaxMatch

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles

/-- Keep the consumer, provider and local name; import the provider's number in place of its function. -/
private def staleDispatch (p : ESTree.Program) : ESTree.Program :=
  { p with body := p.body.map fun t => match t.item with
    | .import_ d => { t with item := .import_ { d with specifiers := d.specifiers.map fun
        | .named (.identifier id) localName =>
          .named (.identifier (if id.name == "twice" then { id with name := "calls" } else id)) localName
        | spec => spec } }
    | _ => t }

private def suite (dir root : System.FilePath) (entry : String) : IO Unit := do
  let (input,s,chunk,steps) ← CorpusBatchFixture.loadWithInput dir entry "safe.yaml" [.ecmascript]
  let (selection,_) ← IO.ofExcept ((SelectorReadback.executePreferred s [] false [chunk] steps).mapError (·.refusal.reason))
  let .batch moves imports order := Resolved.Step.batch selection.steps.toList | throw (IO.userError "expected batch")
  match seen : s.inspectBatch [] moves imports order false with
  | .error why => throw (IO.userError why.reason)
  | .ok a =>
    unless a.resume.get.toOption == some .allOutcomes do throw (IO.userError "plain attempt not accepted")
    let some ⟨selected⟩ := SyntaxMatch.programEq a.candidate selection.state.layout.installed |
      throw (IO.userError "different selected program")
    let v := PreparedReadback.view s a.parts
    let .isTrue display := decEq v.startupDisplay selection.state.startupDisplay |
      throw (IO.userError "different selected display")
    let outputs ← a.parts.toList.mapM fun part => do
      let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
        s.nodes part.file.source (some part.file.name) part.renames.display)
      return ({ programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames } : OutputPart)
    for stale in (if entry == "capture.mjs" then [false,true] else [false]) do
      let name := if stale then "redirect" else entry
      let out := root / name
      let owner := "main/result.mjs"
      let parts := if stale then outputs.map (fun part => match part.programs.get? owner with
        | some p => { part with programs := part.programs.insert owner (staleDispatch p) }
        | none => part) else outputs
      let verdict ← certifyOutput parts out (root / name) fun tree => pure do
        if stale then
          let decoded ← GraphRealization.decode input v tree
          unless decoded.fileUnitPlacements == a.program.fileUnitPlacements do throw "stale dispatch changed owners"
        let ⟨physical⟩ ← PreparedReadback.check input s a.parts a.program tree
        let src ← ScalarStartup.source s.installed v.startupDisplay 128
        let receipt ← InstalledStartup.check input s v tree src fun links => do
          unless AlignedScalarRows.target links == [0,1,2,4,3] do throw "unexpected staged schedule"
          let plan ← PreparedCapturePlan.check links
          return ⟨plan.layout, plan.checkpoint _ _ _⟩
        have bound := receipt.installed.symm.trans (physical.installed (GraphState.inspectBatch_checked seen).1)
        have eq := (Except.ok.inj bound).trans selected
        have _checkpoint : beforeJobs ScalarStartup.world selection.state.startupDisplay 128
            selection.state.layout.installed = .ok () receipt.baseline.evaluated := by
          rw [← display, ← eq]; exact receipt.checkpoint
        have _drained := receipt.baseline.drained
        have _normal : Machine.runProgram ScalarStartup.world selection.state.startupDisplay 128
            selection.state.layout.installed = .ok () receipt.baseline.final := by
          rw [← display, ← eq]; exact receipt.normal
        return receipt.baseline.final.jobs.size
      match verdict with
      | .ok jobs =>
        unless !stale && jobs == 0 && (← (out / entry).pathExists) do throw (IO.userError "unexpected promotion")
        IO.println s!"{entry}: selected plain 01243; staged checkpoint and drain; promoted"
      | .error why =>
        unless stale && why == "reread output differs from the constructed CoreJS program" &&
            !(← out.pathExists) && !(← (root / (".split-proof-" ++ name)).pathExists) do throw (IO.userError why)
        IO.println s!"{entry}: same-owner stale dispatch: {why}; no output"

public def main (args : List String) : IO Unit := do
  let [dir, root] := args | throw (IO.userError "expected fixture and output roots")
  for entry in ["constant.mjs","capture.mjs","write.mjs"] do suite dir root entry

module

public import Operations.InstalledStartup
import Operations.AlignedScalarRows
public import Operations.SelectorReadback
import EsmSplit.CoreJS.SyntaxMatch
import EsmSplit.ESTreeEmit

open EsmSplit EsmSplit.Approaches.Operations CoreJS CoreJS.LinkedBehavior ModuleFiles AlignedScalarRows

namespace EsmSplit.Approaches.Operations.ArithmeticReadbackCases

public abbrev Load := System.FilePath → String → String → IO (GraphInput × GraphState × Resolved.ChunkPlacement × List Resolved.Step)

public abbrev Physical := ∀ (input : GraphInput) {s : GraphState} (a : BatchAttempt s) (tree : Readback),
  LinkedInput.installTemplates a.program s.templates = .ok a.candidate →
  Except String (PLift (reinstall (GraphRealization.decode input {s with parts := a.parts} tree) s.templates = .ok a.candidate))

public abbrev Schedule := ∀ {p q : Program}, CheckedProbePair p q → ∀ (d : Display) (k : Nat),
  Except String (Σ' _ : FixedLayout.Exact [] p q, beforeJobs World.probe d k p = beforeJobs World.probe d k q)

private def redirect (p : ESTree.Program) : ESTree.Program :=
  { p with body := p.body.map fun top => match top.item with
    | .exportNamed e => { top with item := .exportNamed { e with specifiers := e.specifiers.map fun spec =>
        match spec.local_ with
        | .identifier id => if id.name == "before" then
            { spec with local_ := .identifier { id with name := "balance" } } else spec
        | _ => spec } }
    | _ => top }

private def suite (load : Load) (readback : Physical) (schedule : Schedule) (dir root : System.FilePath) (name entry : String) (order : List Nat) : IO Unit := do
  let (input, s, chunk, steps) ← load dir entry (name ++ ".yaml")
  let (selection, _) ← IO.ofExcept ((SelectorReadback.executePreferred s [] false [chunk] steps).mapError (·.refusal.reason))
  let .batch moves imports mode := Resolved.Step.batch selection.steps.toList | throw (IO.userError "expected batch")
  match seen : s.inspectBatch [] moves imports mode false with
  | .error why => throw (IO.userError why.reason)
  | .ok a =>
    unless a.resume.get.toOption == some .allOutcomes &&
        (SyntaxMatch.programEq a.candidate selection.state.layout.installed).isSome do
      throw (IO.userError "plain attempt does not identify selected installation")
    let install := (GraphState.inspectBatch_checked seen).1
    let v := {s with parts := a.parts}
    unless v.startupDisplay == selection.state.startupDisplay do throw (IO.userError "wrong display")
    let outputs ← a.parts.toList.mapM fun part => do
      let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
        s.nodes part.file.source (some part.file.name) part.renames.display)
      return ({ programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames } : OutputPart)
    for test in (if name == "independent" then ["good","short","redirect"] else ["good"]) do
      let out := root / (name ++ "-" ++ test)
      let owner := "main/values.mjs"
      let parts := if test == "redirect" then outputs.map (fun part =>
        match part.programs.get? owner with
        | some raw => { part with programs := part.programs.insert owner (redirect raw) }
        | none => part) else outputs
      let checked ← certifyOutput parts out (root / (name ++ "-" ++ test ++ "-work")) fun tree => pure do
        if test == "redirect" then
          let decoded ← GraphRealization.decode input v tree
          unless decoded.fileUnitPlacements == a.program.fileUnitPlacements do throw "redirect changed placements"
          let actual ← LinkedInput.installTemplates decoded s.templates
          let l ← checkLink actual
          let api ← EntryExports.resolve actual.entry l.linked
          let some cell := api.lookup "before" | throw "lost before export"
          let .ok () endState := Machine.runProgram World.probe v.startupDisplay 128 actual | throw "changed program failed"
          unless (endState.cellAt cell).bind (·.value) == some (.num 15) do throw "redirect did not change snapshot to 15"
        let ⟨installed⟩ ← readback input a tree install
        let k := if test == "short" then 1 else 128
        let observed : ({} : HostPremises).Satisfied World.probe := by simp [HostPremises.Satisfied]
        let src ← MachineStartup.produce [] s.installed v.startupDisplay k observed
        let run ← InstalledStartup.check input s v tree src fun links => do
          unless source links == List.range order.length && target links == order do throw "different reread schedule"
          schedule links v.startupDisplay k
        have bound : run.program = a.candidate := Except.ok.inj (run.installed.symm.trans installed)
        have _selectedNormal := bound ▸ run.normal
        let link := (← checkLink run.program).forWorld World.probe v.startupDisplay
        let api ← EntryExports.resolve run.program.entry link.linked
        let some cell := api.lookup "before" | throw "missing result"
        unless (run.baseline.final.cellAt cell).bind (·.value) == some (.num 10) do throw "wrong snapshot"
        return run.baseline.final.jobs.size
      match checked with
      | .ok n =>
        unless test == "good" && n == 0 && (← (out / entry).pathExists) do throw (IO.userError "unexpected promotion")
        IO.println s!"{name}: {order}, before=10, drained queue={n}, promoted"
      | .error why =>
        let expected := if test == "short" then "machine evaluation exhausted"
          else "reread output differs from the constructed CoreJS program"
        unless test != "good" && why == expected && !(← out.pathExists) do throw (IO.userError s!"{name}/{test}: {why}")
        IO.println s!"{name}/{test}: {why}; no destination"

public def run (load : Load) (readback : Physical) (schedule : Schedule) (dir : System.FilePath) : IO Unit := do
  IO.FS.withTempDir fun root => do
    suite load readback schedule dir root "snapshot" "snapshot.mjs" [1,2,0]
    suite load readback schedule dir root "cross" "entry.mjs" [2,0,1,3,4,5,6]
    suite load readback schedule dir root "independent" "entry.mjs" [0,1,3,4,5,2,6]

end EsmSplit.Approaches.Operations.ArithmeticReadbackCases

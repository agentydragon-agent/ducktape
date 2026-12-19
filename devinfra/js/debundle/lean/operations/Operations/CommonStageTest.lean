module

import Operations.CommonEntry
import Operations.CorpusBatchFixture
import Operations.SelectorReadback
import Operations.InstalledStartup
import Operations.PreparedReadback
import Operations.ScalarStartup
import EsmSplit.ESTreeEmit
import EsmSplit.CoreJS.SyntaxMatch

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles AlignedScalarRows

private structure Case where
  entry : String
  config : String
  ids : List Nat
  publicName : String
  value : Float

private def altered (p : ESTree.Program) : ESTree.Program :=
  { p with body := p.body.map fun top => match top.item with
    | .exportNamed e => { top with item := .exportNamed { e with specifiers := e.specifiers.map fun spec =>
        match spec.local_ with
        | .identifier id => if id.name == "before" then
            { spec with local_ := .identifier { id with name := "balance" } } else spec
        | _ => spec } }
    | .import_ e => { top with item := .import_ { e with specifiers := e.specifiers.map fun
        | .named (.identifier id) localName =>
          .named (.identifier (if id.name == "twice" then {id with name := "calls"} else id)) localName
        | spec => spec } }
    | _ => top }

private def suite (fixture root : System.FilePath) (ps : List HostPromise) (w : World) (profile : HostProfile)
    (evidence : ∀ p d, Except String (MachineStartup.Evidence ps p w d 128))
    (c : Case) (stale : Option String) (reject : Bool) : IO Unit := do
  let (input,s,chunk,steps) ← CorpusBatchFixture.loadWithInput fixture c.entry c.config ps profile
  let selection := SelectorReadback.executePreferred s [] false [chunk] steps
  let (op, selected) : Operation × Option GraphState ← match selection with
    | .ok (sel,_) => do
      if reject then throw (IO.userError "unexpected legacy acceptance")
      pure (Resolved.Step.batch sel.steps.toList, some sel.state)
    | .error r => do
      unless reject && r.refusal.scheduleFailure.isSome do throw (IO.userError r.refusal.reason)
      IO.println s!"{c.entry}/{c.config}: selector refused: {r.refusal.reason}"
      pure (Resolved.Step.batch steps, none)
  let .batch moves imports ord := op | throw (IO.userError "expected batch")
  match seen : s.inspectBatch [] moves imports ord false with
  | .error r => throw (IO.userError r.reason)
  | .ok a =>
    let v := PreparedReadback.view s a.parts
    if let some sel := selected then
      unless a.resume.get.toOption == some .allOutcomes &&
          (SyntaxMatch.programEq a.candidate sel.layout.installed).isSome && sel.startupDisplay == v.startupDisplay do
        throw (IO.userError "selected layout or startup display differs from plain attempt")
    let outputs ← a.parts.toList.mapM fun part => do
      let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
        s.nodes part.file.source (some part.file.name) part.renames.display)
      let programs := match stale with
        | none => programs
        | some m => match programs.get? m with
          | none => programs
          | some prog => programs.insert m (altered prog)
      return ({programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames} : OutputPart)
    let name := c.entry ++ "-" ++ c.config ++ (if stale.isSome then "-stale" else "")
    let out := root / name
    let result ← certifyOutput outputs out (root / (name ++ "-work")) fun tree => pure do
      if stale.isSome then
        let decoded ← GraphRealization.decode input v tree
        unless decoded.fileUnitPlacements == a.program.fileUnitPlacements do throw "changed unit placements"
      let ⟨physical⟩ ← PreparedReadback.check input s a.parts a.program tree
      let src ← evidence s.installed v.startupDisplay
      let run ← InstalledStartup.check input s v tree src fun links => do
        unless source links == List.range c.ids.length && target links == c.ids do throw "different staged rows"
        let cert ← CommonValidator.check links
        return ⟨cert.exactLayout ps, cert.checkpoint w v.startupDisplay 128⟩
      let some sel := selected | throw "integrated checker accepted a rejected control"
      have eq := Except.ok.inj (run.installed.symm.trans (physical.installed (GraphState.inspectBatch_checked seen).1))
      let some ⟨same⟩ := SyntaxMatch.programEq a.candidate sel.layout.installed | throw "installed candidate differs"
      let .isTrue display := decEq v.startupDisplay sel.startupDisplay | throw "display differs"
      have _checkpoint : beforeJobs w sel.startupDisplay 128 sel.layout.installed = .ok () run.baseline.evaluated := by
        rw [←display, ←same, ←eq]; exact run.checkpoint
      have _normal : Machine.runProgram w sel.startupDisplay 128 sel.layout.installed = .ok () run.baseline.final := by
        rw [←display, ←same, ←eq]; exact run.normal
      let link := (← checkLink run.program).forWorld w v.startupDisplay
      let api ← EntryExports.resolve run.program.entry link.linked
      let some cell := api.lookup c.publicName | throw "missing export"
      unless (run.baseline.final.cellAt cell).bind (·.value) == some (.num c.value) &&
          run.baseline.final.jobs.isEmpty do throw "unexpected post-drain observation"
      return ()
    match result with
    | .ok _ =>
      unless !reject && stale.isNone && (← (out / c.entry).pathExists) do throw (IO.userError "unexpected promotion")
      IO.println s!"{name} selected plain {c.ids}; {c.publicName}={c.value}; promoted"
    | .error why =>
      let expected := if stale.isSome then "reread output differs from the constructed CoreJS program" else "conflicting schedule"
      unless (reject || stale.isSome) && why == expected && !(← out.pathExists) do throw (IO.userError s!"{name}: {why}")
      IO.println s!"{name} {c.ids}: {why}; no destination"

/-- The constant/read-only 01423 controls may satisfy the integrated motion laws.
Inspect the fixed pair but never turn that observation into a selected graph. -/
private def disjointEarly (fixture : System.FilePath) (file : String) : IO Unit := do
  let (_,s,chunk,steps) ← CorpusBatchFixture.loadWithInput fixture file "unsafe.yaml" [.ecmascript]
  let .batch ms imports ord := Resolved.Step.batch steps | throw (IO.userError "expected batch")
  let a ← IO.ofExcept ((s.inspectBatch [] ms imports ord false).mapError (·.reason))
  unless target a.pair == [0,1,4,2,3] do throw (IO.userError "unexpected early request")
  let cert ← IO.ofExcept (CommonValidator.check a.pair)
  have _full := (cert.exactLayout [.ecmascript]).allOutcomes
  let verdict := match SelectorReadback.executePreferred s [] false [chunk] steps with
    | .ok (sel,_) => if (SyntaxMatch.programEq a.candidate sel.state.layout.installed).isSome then "selected"
        else "different layout selected"
    | .error why => "refused: " ++ why.refusal.reason
  IO.println s!"{file}/unsafe.yaml 01423 integrated accepts; selector {verdict}; inspection only"

public def main (args : List String) : IO Unit := do
  let [arith, calls, root] := args | throw (IO.userError "expected arithmetic, calls and work directory")
  let arithmetic := suite arith root [] World.probe .standaloneECMAScript fun p d =>
    MachineStartup.produce [] p d 128 (show ({} : HostPremises).Satisfied World.probe by simp [HostPremises.Satisfied])
  let call := suite calls root [.ecmascript] ScalarStartup.world .openWorldReferences fun p d => ScalarStartup.source p d 128
  let independent : Case := ⟨"entry.mjs","independent.yaml",[0,1,3,4,5,2,6],"before",10⟩
  arithmetic ⟨"snapshot.mjs","snapshot.yaml",[1,2,0],"before",10⟩ none false
  arithmetic ⟨"entry.mjs","cross.yaml",[2,0,1,3,4,5,6],"before",10⟩ none false
  arithmetic independent none false
  for (file,n) in [("constant.mjs",0),("capture.mjs",3),("write.mjs",0)] do
    call ⟨file,"safe.yaml",[0,1,2,4,3],"snapshot",n⟩ none false
  arithmetic independent (some "main/values.mjs") false
  call ⟨"capture.mjs","safe.yaml",[0,1,2,4,3],"snapshot",3⟩ (some "main/result.mjs") false
  arithmetic ⟨"entry.mjs","early.yaml",[1,0,2,3,4,5,6],"before",10⟩ none true
  arithmetic ⟨"entry.mjs","advance.yaml",[0,1,2,3,5,4,6],"before",10⟩ none true
  call ⟨"write.mjs","unsafe.yaml",[0,1,4,2,3],"snapshot",0⟩ none true

  for file in ["constant.mjs","capture.mjs"] do disjointEarly calls file

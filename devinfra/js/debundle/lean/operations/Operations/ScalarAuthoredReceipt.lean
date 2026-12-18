module

public import Operations.PreparedReadback
public import Operations.ScalarAuthored
public import Operations.ScalarJoined

public section

namespace EsmSplit.Approaches.Operations.ScalarAuthored

open CoreJS CoreJS.LinkedBehavior ModuleFiles

/-- The published fixture inspects the plain attempt. Bind the arguments to
the resolved operation: matching owners or strength would not identify it. -/
structure Inspection {f : Frozen} (h : Handoff f) where
  initial : GraphState
  initialized : GraphState.init [.ecmascript] ScalarTree.entry h.input = .ok initial
  moves : List MoveOperation
  imports : List (String × List String)
  order : BatchOrder
  resolved : Resolved.Step.batch h.steps = .batch moves imports order
  attempt : BatchAttempt initial
  inspected : initial.inspectBatch [] moves imports order false = .ok attempt
  shape : (ScalarTree.owners attempt.program).Perm ScalarTree.wanted

def inspect {f : Frozen} (h : Handoff f) : Except String (Inspection h) := do
  match initialized : GraphState.init [.ecmascript] ScalarTree.entry h.input with
  | .error why => throw why
  | .ok initial =>
    match resolved : Resolved.Step.batch h.steps with
    | .batch moves imports order =>
      match inspected : initial.inspectBatch [] moves imports order false with
      | .error why => throw why.reason
      | .ok attempt =>
        let .isTrue shape := (inferInstance : Decidable ((ScalarTree.owners attempt.program).Perm ScalarTree.wanted))
          | throw "unexpected owners or request order"
        return ⟨initial, initialized, moves, imports, order, resolved, attempt, inspected, shape⟩
    | _ => throw "expected resolved batch"

variable {f : Frozen} (h : Handoff f) (p : Inspection h)

abbrev Inspection.view {f} {h : Handoff f} (p : Inspection h) := PreparedReadback.view p.initial p.attempt.parts

theorem Inspection.partsOrigin {f} {h : Handoff f} (p : Inspection h) :
    p.attempt.program = ⟨p.initial.entry, p.attempt.parts.toList.flatMap (·.modules)⟩ ∧
      p.initial.FromBatchPlan [] p.moves p.imports p.order false p.attempt.parts :=
  GraphState.inspectBatch_parts p.inspected

/-- Locate source unit 2 at executable rank 1 in the generated pair. The
physical slot counts metadata too, and is recovered from this tree. -/
@[expose] def PairSite (initial final : GraphState) (tree : Readback) : Prop :=
  ∃ raw physical logical site, tree.files.get? ScalarTree.pair = some raw ∧
    ESTreeUnits.nodes raw = .ok physical ∧
    ESTreeUnits.nodes (GraphRealization.restore final ScalarTree.pair raw) = .ok logical ∧
    GraphRealization.Located initial final ScalarTree.pair physical logical
      (LinkedInput.executableSlots physical) 2 1 site

private def checkPairSite (initial final : GraphState) (tree : Readback) : Except String (PLift (PairSite initial final tree)) := do
  match file : tree.files.get? ScalarTree.pair with
  | none => throw "missing generated pair"
  | some raw =>
    match read : ESTreeUnits.nodes raw, restored : ESTreeUnits.nodes (GraphRealization.restore final ScalarTree.pair raw) with
    | .error why, _ | _, .error why => throw why
    | .ok physical, .ok logical =>
      let ⟨site, found⟩ ← GraphRealization.locate initial final ScalarTree.pair physical logical
        (LinkedInput.executableSlots physical) 2 1
      return ⟨⟨raw, physical, logical, site, file, read, restored, found⟩⟩

/-- The captured bytes, inspected batch, reread files and post-drain live
binding stay tied to one installation after the staging callback returns. -/
structure Receipt (selected : ByteArray) (fuel : Nat) (tree : Readback) where
  captured : f.text.toUTF8 = selected
  physical : PreparedReadback.Evidence h.input p.initial p.attempt.parts p.attempt.program tree
  schedule : ScalarSchedule.Witness p.attempt.pair
  run : ScalarJoined.Verified h.input p.initial p.view fuel tree
  sameCandidate : run.program = p.attempt.candidate
  pairSite : PairSite p.initial p.view tree
  exports : PreservesPublicExports p.initial.before.modules p.initial.installed run.program
  requested : h.spec.mode = .inlineInEntry
  effective : h.origin.checked.receipt.mode = .inlineInEntry
  residual : h.origin.checked.remaining = [3] ∧
    SelectorResolution.routed h.origin.checked.chunk none 3 = true
  link : CheckedLink run.program ScalarStartup.world p.view.startupDisplay
  bindings : EntryExports.Bindings
  resolved : EntryExports.resolve run.program.entry link.linked = .ok bindings
  cell : Addr
  exported : bindings.lookup "result" = some cell
  value : (run.source.final.cellAt cell).bind (·.value) = some (.num 14)

/-- Resolve the candidate's public name to an initialized cell in exactly the
state reached by its certified machine run, including the drained jobs. -/
theorem Receipt.normalResult {selected fuel tree} (r : Receipt h p selected fuel tree) :
    ∃ final bindings cell,
      Machine.runProgram ScalarStartup.world p.view.startupDisplay fuel r.run.program = .ok () final ∧
      EntryExports.resolve r.run.program.entry r.link.linked = .ok bindings ∧
      bindings.lookup "result" = some cell ∧ (final.cellAt cell).bind (·.value) = some (.num 14) :=
  ⟨r.run.source.final, r.bindings, r.cell, r.run.normal, r.resolved, r.exported, r.value⟩

def receipt (selected : ByteArray) (fuel : Nat) (tree : Readback) :
    Except String (Receipt h p selected fuel tree) := do
  let .isTrue captured := decEq f.text.toUTF8 selected | throw "captured bytes differ from selected source"
  match requested : h.spec.mode, effective : h.origin.checked.receipt.mode with
  | .inlineInEntry, .inlineInEntry =>
    have mem : 3 ∈ h.origin.checked.remaining := by rw [h.remaining]; simp
    have routed := List.all_eq_true.mp h.origin.checked.assigned 3 mem
    let ⟨physical⟩ ← PreparedReadback.check h.input p.initial p.attempt.parts p.attempt.program tree
    have installed := physical.installed (GraphState.inspectBatch_checked p.inspected).1
    let ⟨pairSite⟩ ← checkPairSite p.initial p.view tree
    let ⟨schedule⟩ ← ScalarSchedule.check p.attempt.pair
    let src ← ScalarStartup.source p.initial.installed p.view.startupDisplay fuel
    let run := ScalarJoined.Verified.ofSchedule installed schedule src
    have same := Except.ok.inj (run.installed.symm.trans installed)
    let link : CheckedLink run.program ScalarStartup.world p.view.startupDisplay :=
      same.symm ▸ p.attempt.pair.after.forWorld ScalarStartup.world p.view.startupDisplay
    match resolved : EntryExports.resolve run.program.entry link.linked with
    | .error why => throw why
    | .ok bindings =>
      match exported : bindings.lookup "result" with
      | none => throw "missing result export"
      | some cell =>
        match value : (run.source.final.cellAt cell).bind (·.value) with
        | some (.num n) =>
          if n14 : n = 14 then
            return ⟨captured, physical, schedule, run, same, pairSite, same.symm ▸ p.attempt.publicExports,
              requested, effective, ⟨h.remaining, by simpa [effective, AuthoredSpec.UnassignedMode.catchall] using routed⟩,
              link, bindings, resolved, cell, exported, by simpa [n14] using value⟩
          else throw "unexpected live result"
        | _ => throw "result export has no numeric value"
  | _, _ => throw "expected inline residual policy"

/-- Print only the inspected parts. Return the actual readback paired with
its receipt only after the physical and machine checks permit promotion. -/
def stageReceipt (selected : ByteArray) (fuel : Nat) (out work : System.FilePath) :
    IO (Except String ((tree : Readback) × Receipt h p selected fuel tree)) := do
  let outputs ← p.attempt.parts.toList.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      p.initial.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames } : OutputPart)
  certifyOutput outputs out work fun tree => pure do
    return ⟨tree, ← receipt h p selected fuel tree⟩

end EsmSplit.Approaches.Operations.ScalarAuthored

end

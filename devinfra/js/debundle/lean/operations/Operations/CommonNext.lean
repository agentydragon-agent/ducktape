module

public import Operations.InstalledExact
public import Operations.CommonEntry
import all Operations.CommonEntry
import all Operations.CommonValidator
import all Operations.Graph

public section

namespace EsmSplit.Approaches.Operations.CommonNext

open CoreJS CoreJS.LinkedBehavior

/-- Recover the ready-state equality from the successful preparation in this
very check. This theorem is erased: it does not prepare or compare links at runtime. -/
theorem readyOfCheck {pair : CheckedProbePair p q} {r}
    (hit : CommonValidator.check pair = .ok r) : pair.before.ready = pair.after.ready := by
  cases h : ScalarSchedule.prepare pair with
  | error why => simp [CommonValidator.check, CommonValidator.checkView, h, bind, Except.bind] at hit
  | ok prepared => exact prepared.rows.aligned.ready

/-- One installed graph step. The source program and original modules remain
the baseline. The new checked program comes from the settled parts; the moves
include all earlier requests. -/
structure Step (s : GraphState) (moves : List MoveOperation) (parts : Array GraphPart) (q : Program) where
  next : GraphState
  baseline : next.installed = s.installed
  original : next.before = s.before
  settled : next.parts = parts
  target : next.layout.installed = q
  requested : next.layout.moves = s.layout.moves ++ moves
  installed : LinkedInput.installTemplates next.checked.program next.templates = .ok q
  placed : PlacementIntent.Realizes next.before next.widths next.layout.moves next.checked.program
  exactLevel : next.layout.strength = .allOutcomes

/-- Consume the placement and public gates for the same candidate whose motion
was checked. Store its already successful link; the old motion continuation
is not an argument. -/
def construct (s : GraphState) (moves : List MoveOperation) (parts : Array GraphPart)
    {q : Program} (pair : CheckedProbePair s.installed q) (r : CommonValidator.Result s.installed q)
    (ready : pair.before.ready = pair.after.ready)
    (publicNames : PreservesPublicExports s.before.modules s.installed q)
    (install : LinkedInput.installTemplates ⟨s.entry, parts.toList.flatMap (·.modules)⟩ s.templates = .ok q)
    (placement : PlacementIntent.Realizes s.before s.widths (s.layout.moves ++ moves)
      ⟨s.entry, parts.toList.flatMap (·.modules)⟩) : Step s moves parts q :=
  let saved := InstalledExact.savedSchedule pair ready r s.promises
  let layout : CheckedLayout s.promises s.installed s.before.modules :=
    { installed := q, link := .ok pair.after, proof := saved.proof, publicExports := publicNames,
      moves := s.layout.moves ++ moves }
  ⟨{ s with parts, layout }, rfl, rfl, rfl, rfl, rfl, install, placement,
    InstalledExact.savedSchedule_strength pair ready r s.promises⟩

/-- Adapter for the existing exports-first fixed-plan inspection. Its public
theorems identify the program, placement and installed candidate. -/
def ofInspection {s : GraphState} {existing moves rows order flag} {a : BatchAttempt s}
    (seen : s.inspectBatch existing moves rows order flag = .ok a)
    (r : CommonValidator.Result s.installed a.candidate) (hit : CommonValidator.check a.pair = .ok r) :
    Step s moves a.parts a.candidate :=
  construct s moves a.parts a.pair r (readyOfCheck hit) a.publicExports
    (by rw [← (s.inspectBatch_parts seen).1]; exact (s.inspectBatch_checked seen).1)
    (by rw [← (s.inspectBatch_parts seen).1]; exact (s.inspectBatch_checked seen).2.1)

end EsmSplit.Approaches.Operations.CommonNext
end

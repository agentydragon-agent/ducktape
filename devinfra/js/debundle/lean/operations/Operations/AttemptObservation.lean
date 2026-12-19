module

public import Operations.Graph

public section

namespace EsmSplit.Approaches.Operations.AttemptObservation

open CoreJS CoreJS.LinkedBehavior

/-- One fixed planning flag, before selection. An inspector refusal hides the
pair; it does not establish that the ordinary attempt stopped at that guard. -/
structure Row (α : Type) where
  ordinary : Except Refusal Strength
  inspected : Except Refusal α

/-- The callback receives the linked pair before resuming motion. It cannot
replace the ordinary verdict. In particular a consumer can project a common
validator result here without making that validator part of selection. -/
def observe (s : GraphState) (existing : List String) (moves : List MoveOperation)
    (imports : List (String × List String)) (order : BatchOrder) (retain : Bool)
    (onPair : {q : Program} → CheckedProbePair s.installed q → α) : Row α :=
  match s.inspectBatch existing moves imports order retain with
  | .ok attempt => ⟨attempt.resume.get, .ok (onPair attempt.pair)⟩
  | .error why => ⟨s.batchVerdict existing moves imports order retain, .error why⟩

/-- Includes the original refusal object, not just its reason or verdict class. -/
theorem ordinary_eq (s : GraphState) (existing moves imports order retain)
    (onPair : {q : Program} → CheckedProbePair s.installed q → α) :
    (observe s existing moves imports order retain onPair).ordinary =
      s.batchVerdict existing moves imports order retain := by
  cases h : s.inspectBatch existing moves imports order retain with
  | error => simp [observe, h]
  | ok a => simpa [observe, h] using (GraphState.inspectBatch_checked h).2.2

end EsmSplit.Approaches.Operations.AttemptObservation

end

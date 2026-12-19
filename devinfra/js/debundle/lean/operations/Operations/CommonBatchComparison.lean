module

public import Operations.Graph
public import Operations.CommonEntry

public section

namespace EsmSplit.Approaches.Operations.CommonBatchComparison

open CoreJS CoreJS.LinkedBehavior

/-- Evidence from both gates on the observed candidate, with no next graph. -/
structure Certified {s : GraphState} (a : MotionAttempt s) where
  schedule : CommonValidator.Result s.installed a.candidate
  entry : SameExports s.installed a.candidate
  publicExports : PreservesPublicExports s.before.modules s.installed a.candidate

structure Compared (s : GraphState) where
  attempt : MotionAttempt s
  alternative : Thunk (Except Refusal (Certified attempt))

private def compare {s : GraphState} (a : MotionAttempt s) : Compared s :=
  ⟨a, Thunk.mk fun _ => do
    let motion ← (CommonValidator.check a.pair).mapError Refusal.ofReason
    let ⟨entry, others⟩ := (← a.checkExports.get).down
    return ⟨motion, entry, others⟩⟩

/-- Compare one explicitly supplied flag; neither path chooses a retry. -/
def observe (s : GraphState) (existing : List String) (moves : List MoveOperation)
    (imports : List (String × List String)) (order : BatchOrder) (retain : Bool) :=
  (s.observeBeforeMotion existing moves imports order retain).map compare

theorem erase (s : GraphState) (existing : List String) (moves : List MoveOperation)
    (imports : List (String × List String)) (order : BatchOrder) (retain : Bool) :
    ((observe s existing moves imports order retain).bind fun c => c.attempt.resume.get) =
      s.batchVerdict existing moves imports order retain := by
  rw [← s.observeBeforeMotion_erase]
  unfold observe
  cases s.observeBeforeMotion existing moves imports order retain <;> rfl

end EsmSplit.Approaches.Operations.CommonBatchComparison
end

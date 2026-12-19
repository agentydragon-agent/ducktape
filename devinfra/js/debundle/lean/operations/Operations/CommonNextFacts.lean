module

public import Operations.CommonEntry
public import Operations.Graph
import all Operations.CommonEntry
import all Operations.CommonValidator
import all Operations.Graph

namespace EsmSplit.Approaches.Operations.CommonNext

open CoreJS CoreJS.LinkedBehavior

/-- Recover the ready-state equality from the successful preparation in this
very check. This theorem is erased: it does not prepare or compare links at runtime. -/
public theorem readyOfCheck {pair : CheckedProbePair p q} {r}
    (hit : CommonValidator.check pair = .ok r) : pair.before.ready = pair.after.ready := by
  cases h : ScalarSchedule.prepare pair with
  | error why => simp [CommonValidator.check, CommonValidator.checkView, h, bind, Except.bind] at hit
  | ok prepared => exact prepared.rows.aligned.ready

public theorem raw (s : GraphState) : s.checked.program = ⟨s.entry, s.parts.toList.flatMap (·.modules)⟩ := by
  simp only [GraphState.checked, GraphState.together]

end EsmSplit.Approaches.Operations.CommonNext

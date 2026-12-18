module

public import Operations.BatchSelectionTest

namespace EsmSplit.Approaches.Operations.BatchGateTest

/-- A caller can discharge the gate using only ordinary inspection results,
without opening the planner or deciding equality of two graph states. -/
public theorem inspected_gate {s : GraphState} {existing moves rows order plain kept}
    (left : s.inspectBatch existing moves rows order false = .ok plain)
    (right : s.inspectBatch existing moves rows order true = .ok kept)
    (same : plain.program.evalOrder = kept.program.evalOrder) :
    BatchSelectionTest.batch s existing moves rows order =
      (s.apply (.batch moves rows order) existing).map (false, ·) := by
  obtain ⟨p, hp⟩ := GraphState.inspectBatch_parts left
  obtain ⟨q, hq⟩ := GraphState.inspectBatch_parts right
  exact BatchSelectionTest.suppressed (Or.inr ⟨_, _, hp, hq, by simpa only [← p, ← q] using same⟩)

end EsmSplit.Approaches.Operations.BatchGateTest

module

public import Operations.Graph
public import Operations.ScalarSchedule

public section

namespace EsmSplit.Approaches.Operations.AttemptComparison

open CoreJS CoreJS.LinkedBehavior

/-- Offline observations on one fixed plan. The legacy thunk is forced here,
never by the scalar validator or the publication callback. Neither verdict
says that the retry selector visited this plan. -/
structure Row where
  retain : Bool
  legacy : Except Refusal Strength
  scalar : Except String Strength

def ofInspection {s : GraphState} {existing moves imports order retain} {a : BatchAttempt s}
    (_seen : s.inspectBatch existing moves imports order retain = .ok a) : Row :=
  ⟨retain, a.resume.get, (ScalarSchedule.check a.pair).map fun _ => .allOutcomes⟩

end EsmSplit.Approaches.Operations.AttemptComparison

end

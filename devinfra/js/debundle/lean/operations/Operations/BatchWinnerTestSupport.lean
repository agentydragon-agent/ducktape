module

public import Operations.Graph
public import EsmSplit.CoreJS.SyntaxMatch

namespace EsmSplit.Approaches.Operations.BatchWinnerTestSupport

open CoreJS CoreJS.LinkedBehavior

/-- Carry the fixed flag's equality to the ordinary checker. Inspection errors
are not motion verdicts and are deliberately outside this witness. -/
public def inspect (s : GraphState) (moves : List MoveOperation) (rows : List (String × List String))
    (order : BatchOrder) (flag : Bool) : IO { a : BatchAttempt s //
      a.resume.get = s.batchVerdict [] moves rows order flag } := do
  match h : s.inspectBatch [] moves rows order flag with
  | .error why => throw (IO.userError why.reason)
  | .ok a => return ⟨a, (GraphState.inspectBatch_checked h).2.2⟩

/-- Tag successes before using the production preference function. Callers
supply only the alternative relevant to their example. On two failures keep
the first for comparison; GraphState.apply also records the second separately. -/
public def winner (plain : Except Refusal Strength) (retry : Option (Except Refusal Strength)) :
    Except Refusal (Bool × Strength) :=
  preferRequests Prod.snd (fun first _ => first) (plain.map (false, ·))
    fun _ => retry.map fun result => result.map (true, ·)

end EsmSplit.Approaches.Operations.BatchWinnerTestSupport

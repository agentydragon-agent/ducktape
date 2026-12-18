module

import Operations.ScalarAuthored

open EsmSplit.Approaches.Operations

/-- Offline comparison with the legacy fixed-plan motion checker. The receipt
does not demand its verdict. One resume suffices; do not rerun apply or a retry. -/
public def main (args : List String) : IO Unit := do
  let [root] := args | throw (IO.userError "expected configured scalar fixture")
  let f ← ScalarAuthored.load root
  let h ← IO.ofExcept (ScalarAuthored.resolve f)
  let initial ← IO.ofExcept ((GraphState.init [.ecmascript] ScalarTree.entry h.input).mapError toString)
  let .batch moves imports order := Resolved.Step.batch h.steps | throw (IO.userError "expected resolved batch")
  match seen : initial.inspectBatch [] moves imports order false with
  | .error why => throw (IO.userError why.reason)
  | .ok attempt =>
    match full : attempt.resume.get with
    | .ok .allOutcomes =>
      have _verdict : initial.batchVerdict [] moves imports order false = .ok .allOutcomes :=
        (GraphState.inspectBatch_checked seen).2.2.symm.trans full
      pure ()
    | .ok strength => throw (IO.userError s!"plain plan reached only {repr strength}")
    | .error why => throw (IO.userError why.reason)

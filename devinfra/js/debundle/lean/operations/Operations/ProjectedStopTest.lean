module

import Operations.ExchangeTransfer
import Operations.ProjectedStop
import Operations.Schedule

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def program (moved : Bool) : Program :=
  let stop := (0, Stmt.expr (.prim (.unresolvedImport none "pkg") []))
  let write := (1, Stmt.decl .const "tag" (.str "y"))
  ⟨"entry", [⟨"entry", [], if moved then [write, stop] else [stop, write], [("tag","tag")]⟩]⟩

public def main : IO Unit := do
  let pair ← IO.ofExcept (checkProbePair (program false) (program true))
  let .exchanged _ (.ordinary verdict) (some _) plan ← IO.ofExcept (checkLinkedMove [] pair true)
    | throw (IO.userError "expected ordinary linked fallback with exact refusal")
  unless verdict.strength == .upToStop do throw (IO.userError s!"unexpected strength {repr verdict.strength}")
  let .script _ steps := plan | throw (IO.userError "expected unproved script")
  unless steps.materialize == some [0] && (plan.checkedFor? pair).isNone do
    throw (IO.userError "expected one exchange without a family")

  let some ⟨stop⟩ := ProjectedStop.check? pair [] | throw (IO.userError "lost the machine stop")
  have _allWorlds : Machine.Suspending.SameExit (HostPromise.Worlds []) (program false) (program true) .stop := stop
  let accepted ← IO.ofExcept ((checkLinkedRows [] pair.before pair.after {}).mapError (·.reason))
  unless accepted.strength == .upToStop do throw (IO.userError "expected projected rows with stops=true")
  -- A full-state receipt would be wrong even at the budget of the stop proof.
  let exports ← IO.ofExcept (EntryExports.resolve (program false).entry pair.before.linked)
  let some tag := exports.lookup "tag" | throw (IO.userError "missing exported tag cell")
  let run := Machine.runProgram World.probe [] 4
  match l : run (program false), r : run (program true) with
  | .unknown _ s, .unknown _ t =>
    if different : s.cellAt tag ≠ t.cellAt tag then
      have _noExact : ¬ Machine.Suspending.Equivalent .allOutcomes (HostPromise.Worlds [])
          (program false) (program true) := by
        intro exact
        have eq := exact World.probe (by simp [HostPromise.Worlds]) [] 4
        change run (program false) = run (program true) at eq
        rw [l, r] at eq
        exact different (congrArg (·.cellAt tag) (Res.unknown.inj eq).2)
      pure ()
    else throw (IO.userError "expected different stopped bindings")
  | _, _ => throw (IO.userError "expected both machine runs to stop")
  let normal : Program := ⟨"entry", [⟨"entry", [], [(1, .decl .const "tag" (.str "y"))], [("tag","tag")]⟩]⟩
  for (p,q) in [(normal, program true), (program false, normal)] do
    let other ← IO.ofExcept (checkProbePair p q)
    if (ProjectedStop.check? other []).isSome then
      throw (IO.userError "accepted a normally completing side as an unresolved import stop")

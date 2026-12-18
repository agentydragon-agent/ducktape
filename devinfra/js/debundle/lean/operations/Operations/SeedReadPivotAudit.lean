module

public import Operations.MixedSeedPivotAudit
public import Operations.SeedReadPivot
public import EsmSplit.CoreJS.Scope
public import EsmSplit.CoreJS.ThrowEquivalent

public section

namespace EsmSplit.Approaches.Operations.SeedReadPivot

open CoreJS CoreJS.LinkedBehavior

/-- Interpret the retained frame on the recursive semantics. A completed read
only restores the region; a successful pivot preserves the foreign cell. -/
theorem Rows.runs (h : Rows s us vs) (w : World) (d : Display) (n : Nat) :
    runUnits n us (linkState w d s) = runUnits n vs (linkState w d s) := by
  cases h with
  | @swap seed peer id writer reader env x y name v c b data vs write read cell owned frame budget target =>
    rw [← runUnits_same n target.same]
    match n with
    | 0 | 1 => rfl
    | n+2 =>
      have away : c.region ≠ id+1 := by
        have isolated := frame.scope (peer, .expr (.var y), reader) (by simp)
        apply (isolated.2 (.cell c) ?_).1
        simp [Stmt.free, Expr.free, Env.capture, Env.nodes, read]
      apply crossReads (ws := [(peer,.expr (.var y),reader)]) write cell away owned w d n
      intro u hu t live
      obtain rfl := List.mem_singleton.mp hu
      exact readRun read live peer n

/-- The [1] case keeps the former weak verdict even though these particular
three rows agree at all recursive budgets. Startup is still script-gated. -/
theorem Checked.holds {pair : CheckedProbePair p q} (h : Checked pair) (ps : List HostPromise) :
    Strength.upToStop.Holds (HostPromise.Worlds ps) p q := by
  cases h.rows with
  | mixed rows => exact rows.holds h.initial ps
  | single rows =>
    have runs : ScheduleEquivalent .allOutcomes (HostPromise.Worlds ps) p q := by
      intro w _ d n
      rw [run_after_link n (pair.before.forWorld w d), run_after_link n (pair.after.forWorld w d)]
      change runUnits n _ (linkState w d pair.before.ready) = runUnits n _ (linkState w d pair.after.ready)
      rw [← h.initial]
      exact rows.runs w d n
    exact ⟨preserves_of_runs runs, stopEquivalent_of_runs runs⟩

end EsmSplit.Approaches.Operations.SeedReadPivot
end

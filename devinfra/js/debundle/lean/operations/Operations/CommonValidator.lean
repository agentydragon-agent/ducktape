module

public import Operations.GuardedPlan

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior ScalarSchedule AlignedScalarRows ScheduleFrontier

variable {p q : Program} {pair : CheckedProbePair p q} {f : Nat → Effect}

/-- The two interpreters share slots, ranks and classified effects, but have
their own reached-cut invariants and fuel metrics. -/
structure Cuts (h : GuardedPlan.Witness pair f) : Prop where
  eval : ∀ w d n, Nonempty (ProjectedSchedule.Cuts h.plan (unitAt pair)
    (runUnits n) (linkState w d pair.before.ready))
  machine : ∀ w d n, Nonempty (ProjectedSchedule.Cuts h.plan (unitAt pair)
    (Machine.runUnits n) (linkState w d pair.before.ready))

/-- Build the footprint table from the aligned source. The continuation can
retain reached evidence: it receives the witness for this exact table. -/
structure Summary (pair : CheckedProbePair p q) where
  effect : Nat → Effect
  finish : (h : GuardedPlan.Witness pair effect) → Except String (PLift (Cuts h))

structure Result (p q : Program) where
  exactLayout : ∀ ps : List HostPromise, FixedLayout.Exact ps p q
  checkpoint : ∀ w d n, beforeJobs w d n p = beforeJobs w d n q

/-- The existing ECMAScript consumer is a specialization of the same certificate. -/
def Result.layout (r : Result p q) : FixedLayout.Exact [.ecmascript] p q := r.exactLayout [.ecmascript]

/-- Source recognition follows row alignment; semantic evidence is consumed
only after the one authoritative frontier scan. Neither error path retries. -/
def checkWith (pair : CheckedProbePair p q) (summarize : Unit → Summary pair) : Except String (Result p q) := do
  let x := slots pair
  let ⟨⟨aligned, keys⟩⟩ ← AlignedScalarRows.checkWith pair (C := x.check = true) fun _ => do
    let ⟨ok⟩ ← x.checkKeys
    have cov := ScheduleIndex.coverage ok
    return ⟨⟨ok, by simpa [x, slots, ScheduleIndex.ofKeys] using cov.distinct,
      by simpa [x, slots, ScheduleIndex.ofKeys] using cov.keyPerm⟩⟩
  let summary := summarize ()
  if ok : ScheduleFrontier.scan summary.effect x.rank {} x.source then
    let h : GuardedPlan.Witness pair summary.effect := ⟨aligned, ScheduleIndex.validated keys ok⟩
    let ⟨cuts⟩ ← summary.finish h
    return ⟨fun ps => h.exactLayout ps (fun w _ d n => cuts.eval w d n), fun w d n => by
      obtain ⟨c⟩ := cuts.machine w d n
      exact h.checkpoint w d n c⟩
  else throw "conflicting schedule"

end EsmSplit.Approaches.Operations.CommonValidator

end

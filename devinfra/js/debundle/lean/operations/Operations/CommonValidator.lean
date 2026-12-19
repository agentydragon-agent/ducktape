module

public import Operations.GuardedPlan

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior ScalarSchedule ScheduleFrontier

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

/-- Select a proof before scanning. Only mixed literal schedules may
project away inert slots; guarded cuts refer to the full plan. -/
inductive View (pair : CheckedProbePair p q) where
  | literal (mode : Mode)
  | guarded (summary : Summary pair)

def checkViewDetailed (pair : CheckedProbePair p q)
    (choose : PreparedSlots pair → Except String (View pair)) : Except ScheduleIndex.Failure (Result p q) := do
  let prepared ← (ScalarSchedule.prepare pair).mapError .other
  match ← (choose prepared).mapError .other with
  | .literal mode =>
    let ⟨h⟩ ← ScalarSchedule.checkPreparedDetailed prepared mode
    return ⟨h.exactLayout, h.checkpoint⟩
  | .guarded s =>
    let ⟨h⟩ ← GuardedPlan.scanDetailed prepared s.effect
    let ⟨cuts⟩ ← (s.finish h).mapError .other
    return ⟨fun ps => h.exactLayout ps (fun w _ d n => cuts.eval w d n), fun w d n => by
      obtain ⟨c⟩ := cuts.machine w d n
      exact h.checkpoint w d n c⟩

/-- The soundness statement uses the effect table actually selected for this
pair, with the projected slot index only in a mixed literal view. -/
def View.Valid (v : View pair) (b : ScheduleIndex.Blocker) : Prop :=
  match v with
  | .literal mode => b.Valid (slots pair mode) (effect ∘ mode.unitAt pair)
  | .guarded summary => b.Valid (slots pair) summary.effect

theorem checkViewDetailed_sound {choose msg b}
    (h : checkViewDetailed pair choose = .error (.conflict msg b)) :
    ∃ prep v, ScalarSchedule.prepare pair = .ok prep ∧ choose prep = .ok v ∧ v.Valid b := by
  unfold checkViewDetailed at h
  obtain ⟨prep, hp, h⟩ := ScheduleIndex.Failure.afterOther h
  obtain ⟨v, hv, h⟩ := ScheduleIndex.Failure.afterOther h
  refine ⟨prep,v,hp,hv,?_⟩
  cases v with
  | literal mode =>
    rcases ScheduleIndex.Failure.atBind h with err | ⟨_,_,falseHit⟩
    · exact ScalarSchedule.checkPreparedDetailed_sound err
    · cases falseHit
  | guarded s =>
    rcases ScheduleIndex.Failure.atBind h with err | ⟨⟨w⟩,_,rest⟩
    · exact GuardedPlan.scanDetailed_sound err
    · obtain ⟨_,_,falseHit⟩ := ScheduleIndex.Failure.afterOther rest
      cases falseHit

def checkView (pair : CheckedProbePair p q)
    (choose : PreparedSlots pair → Except String (View pair)) : Except String (Result p q) :=
  (checkViewDetailed pair choose).mapError ScheduleIndex.Failure.erase

end EsmSplit.Approaches.Operations.CommonValidator

end

module

public import EsmSplit.CoreJS.LinkWorld
public import EsmSplit.CoreJS.SuspendingEquivalence
public import EsmSplit.CoreJS.Transition

@[expose] public section

/-!
# Weak equivalence before the job drain

Each observation has its own fuel witness. Only a normal result can
start the suffix, so it retains the whole state. On an abrupt exit use
the same rooted heap views and pending FIFO as the production machine.
-/

namespace CoreJS.Machine.Suspending

open LinkedBehavior LinkedBehavior.JobObservation

variable {w : World} {select : Exit → Prop} {left right : Nat → Res w Unit}

/-- The selected exits include user throws for both weak strengths,
and also model stops and engine diagnostics for `upToStop`. -/
structure SegmentEquiv (select : Exit → Prop) (left right : Nat → Res w Unit) : Prop where
  normal : ∀ final, (∃ n, left n = .ok () final) ↔ ∃ n, right n = .ok () final
  abrupt : ∀ e, select e → ∀ obs, (∃ n, Observes (left n) e obs) ↔ ∃ n, Observes (right n) e obs

namespace SegmentEquiv

/-- The prefix can already have produced the observation, or it can
return normally and pass its entire state to the continuation. In the
latter case raise both witnesses to their maximum, including when the
continuation enqueues more jobs. -/
private theorem bind_iff (test : Res w Unit → Prop) (nf : ¬ test .fuel)
    (first : ∀ {n m : Nat}, n ≤ m → (left n).le (left m))
    {k : Nat → M w Unit} (more : ∀ {n m : Nat}, n ≤ m → k n ⊑ k m) :
    (∃ n, test ((left n).bindM (fun _ => k n))) ↔
      (∃ n, test (left n) ∧ ∀ s, left n ≠ .ok () s) ∨
      ∃ s, (∃ n, left n = .ok () s) ∧ ∃ m, test (k m s) := by
  constructor
  · rintro ⟨n, seen⟩
    cases h : left n with
    | ok _ s => exact .inr ⟨s, ⟨n, h⟩, n, by rw [h] at seen; exact seen⟩
    | _ => exact .inl ⟨n, by rw [h] at seen ⊢; exact seen, by simp [h]⟩
  · rintro (⟨n, seen, stopped⟩ | ⟨s, ⟨n, hit⟩, m, seen⟩)
    · refine ⟨n, ?_⟩
      cases h : left n with
      | ok _ s => exact (stopped s h).elim
      | _ => rw [h] at seen; exact seen
    · have a := (first (Nat.le_max_left n m)).resolve_left (by simp [hit])
      have b := (more (Nat.le_max_right n m) s).resolve_left (fun h => nf (h ▸ seen))
      exact ⟨max n m, by rw [← a, hit, Res.bindM, ← b]; exact seen⟩

/-- Continue two segments with the same monotone machine action. -/
theorem bind (same : SegmentEquiv select left right)
    (a : ∀ {n m : Nat}, n ≤ m → (left n).le (left m))
    (b : ∀ {n m : Nat}, n ≤ m → (right n).le (right m))
    {k : Nat → M w Unit} (more : ∀ {n m : Nat}, n ≤ m → k n ⊑ k m) :
    SegmentEquiv select (fun n => (left n).bindM (fun _ => k n))
      (fun n => (right n).bindM (fun _ => k n)) := by
  constructor
  · intro final
    have no (r : Res w Unit) : ¬ (r = .ok () final ∧ ∀ s, r ≠ .ok () s) :=
      fun ⟨done, h⟩ => h final done
    refine (bind_iff (fun r => r = .ok () final) (by simp) a more).trans ?_
    apply Iff.trans _ (bind_iff (fun r => r = .ok () final) (by simp) b more).symm
    simp only [no, same.normal]
  · intro e _selected obs
    have stopped (r : Res w Unit) :
        (Observes r e obs ∧ ∀ s, r ≠ .ok () s) ↔ Observes r e obs :=
      and_iff_left_of_imp fun seen s h => by rw [h] at seen; exact seen
    refine (bind_iff (fun r => Observes r e obs) (by simp [Observes]) a more).trans ?_
    apply Iff.trans _ (bind_iff (fun r => Observes r e obs) (by simp [Observes]) b more).symm
    simp only [stopped, same.abrupt e _selected obs, same.normal]

variable {xs ys : List LinkedUnit} {s t : State w}

private theorem normal_iff {n : Nat} {final : State w}
    (hit : runUnits n xs s = .ok () final)
    (test : Res w Unit → Prop) (nf : ¬ test .fuel) :
    (∃ m, test (runUnits m xs s)) ↔ test (.ok () final) := by
  constructor
  · rintro ⟨m, seen⟩
    have a := (runUnits_le (Nat.le_max_left m n) xs s).resolve_left (fun h => nf (h ▸ seen))
    have b := (runUnits_le (Nat.le_max_right m n) xs s).resolve_left (by simp [hit])
    rwa [a, ← b, hit] at seen
  · intro seen
    exact ⟨n, by rwa [hit]⟩

/-- Normal witnesses need not share a bound. Determinacy at larger
bounds rules out every other observable outcome. -/
theorem of_normal {n m : Nat} {final : State w}
    (a : runUnits n xs s = .ok () final) (b : runUnits m ys t = .ok () final) :
    SegmentEquiv select (fun i => runUnits i xs s) (fun i => runUnits i ys t) := by
  have same (test : Res w Unit → Prop) (nf : ¬ test .fuel) :=
    (normal_iff a test nf).trans (normal_iff b test nf).symm
  exact ⟨fun u => same (· = .ok () u) (by simp),
    fun e _ obs => same (fun r => Observes r e obs) (by simp [Observes])⟩

private theorem append_eq (n : Nat) (pre suffix : List LinkedUnit) :
    (runUnits n (pre ++ suffix) : M w Unit) =
      (runUnits n pre >>= fun _ => runUnits n suffix) := by
  induction pre with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.cons_append, runUnits, ih, bind_assoc]

/-- A suffix may read any binding, publish a closure, enqueue work or throw. -/
theorem append (same : SegmentEquiv select (fun n => runUnits n xs s) (fun n => runUnits n ys t))
    (suffix : List LinkedUnit) :
    SegmentEquiv select (fun n => runUnits n (xs ++ suffix) s)
      (fun n => runUnits n (ys ++ suffix) t) := by
  simp only [append_eq, M.bind_result]
  exact same.bind (fun h => runUnits_le h xs s) (fun h => runUnits_le h ys t)
    (k := fun n => runUnits n suffix) (fun h => runUnits_le h suffix)

/-- The production FIFO checkpoint uses the same bound for each activation
and for the number of jobs. A throw bypasses it, preserving pending work. -/
theorem drain (same : SegmentEquiv select (fun n => runUnits n xs s) (fun n => runUnits n ys t)) :
    SegmentEquiv select (fun n => (runUnits n xs s).bindM (fun _ => drainJobs n n))
      (fun n => (runUnits n ys t).bindM (fun _ => drainJobs n n)) :=
  same.bind (fun h => runUnits_le h xs s) (fun h => runUnits_le h ys t)
    (k := fun n => drainJobs n n) (fun h => drainJobs_le h h)

end SegmentEquiv

variable {p q : Program} {worlds : World → Prop}

/-- Compare the actual linked schedules for each permitted world and display.
The link identities come from the probe; the runs are not specialized to it. -/
def Segments (select : Exit → Prop) (worlds : World → Prop) (pair : CheckedProbePair p q) : Prop :=
  ∀ w, worlds w → ∀ d, SegmentEquiv select
    (fun n => runUnits n (unitsOf pair.before.linked) (linkState w d pair.before.ready))
    (fun n => runUnits n (unitsOf pair.after.linked) (linkState w d pair.after.ready))

theorem Segments.finish {pair : CheckedProbePair p q} (same : Segments select worlds pair) :
    SameNormal worlds p q ∧ ∀ e, select e → SameExit worlds p q e := by
  have done (w : World) (hw : worlds w) (d : Display) :
      SegmentEquiv select (fun n => runProgram w d n p) (fun n => runProgram w d n q) := by
    simpa only [runProgram, M.bind_result, link_from_probe pair.before w d,
      link_from_probe pair.after w d, Res.bindM] using (same w hw d).drain
  constructor
  · intro w hw d final
    simpa [Ends] using (done w hw d).normal final
  · intro e he w hw d obs
    rw [reaches_iff_run, reaches_iff_run]
    exact (done w hw d).abrupt e he obs

theorem Equivalent.upToStop_of_segments (pair : CheckedProbePair p q)
    (same : Segments (fun _ => True) worlds pair) : Equivalent .upToStop worlds p q :=
  ⟨same.finish.1, fun e => same.finish.2 e trivial⟩

theorem Equivalent.endings_of_segments (pair : CheckedProbePair p q)
    (same : Segments (fun e => ∃ v, e = .user v) worlds pair) : Equivalent .endings worlds p q :=
  ⟨same.finish.1, fun v => same.finish.2 (.user v) ⟨v, rfl⟩⟩

end CoreJS.Machine.Suspending

end

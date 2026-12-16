module

public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.Request.Allocation

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {α β : Type}

/-- Allocation may grow individual rows. A machine computation preserves the
number of object and binding regions even on a caught throw or a model stop.
It need not preserve any individual value, continuation or job. -/
def Extent (m : M W α) : Prop :=
  ∀ s, (m s).StateOutcome (fun t => t.heap.size = s.heap.size ∧ t.cells.size = s.cells.size)

namespace Extent

variable {m : M W α}

theorem ofFrames (framed : ∀ r, Frames r (fun _ => False) m) : Extent m := by
  intro s
  exact ((framed (s.region+1)).preserves s (by omega)).mapState fun _ h => h.regions

theorem bind {k : α → M W β} (first : Extent m) (next : ∀ a, Extent (k a)) :
    Extent (m >>= k) := by
  intro s
  have h := first s
  rw [M.bind_apply]
  cases ran : m s <;> rw [ran] at h <;> try exact h
  case ok a t =>
    change t.heap.size = s.heap.size ∧ t.cells.size = s.cells.size at h
    rw [← h.1, ← h.2]
    exact next a t

theorem pure (a : α) : Extent (Pure.pure a : M W α) := fun _ => ⟨rfl, rfl⟩

theorem map (f : α → β) (h : Extent m) : Extent (f <$> m) := by
  rw [map_eq_pure_bind]
  exact h.bind fun _ => pure _

theorem attempt (h : Extent m) : Extent (CoreJS.attempt m) := by
  intro s
  have keep := h s
  unfold CoreJS.attempt
  cases ran : m s <;> rw [ran] at keep <;> exact keep

theorem inRegion (id : Nat) (h : Extent m) : Extent (CoreJS.inRegion id m) := by
  intro s
  have keep := h {s with region := id+1}
  rw [inRegion_result]
  cases ran : m {s with region := id+1} <;> rw [ran] at keep <;> exact keep

theorem guarded {action : M W Next} (h : Extent action) : Extent (Machine.guarded action) := by
  refine h.attempt.bind ?_
  intro result
  cases result <;> exact pure _

theorem step {h : Hooks W} (start : ∀ c, Extent (enter h c))
    (resumeFrame : ∀ r f, Extent (resume h r f))
    (unwindFrame : ∀ v f, Extent (unwind h v f)) (c : Config) : Extent (Machine.step h c) := by
  obtain ⟨control, k⟩ := c
  unfold Machine.step
  split
  · exact map _ (guarded (resumeFrame _ _))
  · exact map _ (guarded (unwindFrame _ _))
  · exact map _ (guarded (start _))

theorem readVar (env : Env) (x : Name) : Extent (CoreJS.readVar env x : M W Val) := by
  unfold CoreJS.readVar
  split
  · exact fun _ => ⟨rfl, rfl⟩
  · refine bind (m := getState) (fun _ => ⟨rfl, rfl⟩) ?_
    intro s
    split
    · exact pure _
    · unfold Error.raiseNative
      split
      · exact fun _ => ⟨rfl, rfl⟩
      · exact (ofFrames fun r => frames_alloc r _ _).bind fun _ _ => ⟨rfl, rfl⟩
    · split <;> exact fun _ => ⟨rfl, rfl⟩

/-- At [Await](https://tc39.es/ecma262/#sec-await) the machine stops
with saved frames. Reading a statement operand may itself throw. -/
theorem stop {c : Config} {action : M W Ret} (hit : c.stop? = some action) : Extent action := by
  unfold Config.stop? at hit
  split at hit
  · rename_i finished h
    unfold Config.finished? at h
    split at h <;> cases h <;> cases hit <;> exact fun _ => ⟨rfl, rfl⟩
  · split at hit
    · rename_i read k h
      unfold Config.pause? at h
      split at h <;> cases h <;> cases hit
      · exact map _ (pure _)
      · exact map _ (readVar _ _)
    · contradiction

theorem run_succ {n : Nat} (previous : ∀ c, Extent (Machine.run n c : M W Ret))
    (advance : ∀ c, Extent (Machine.step (hooks W n) c)) (c : Config) :
    Extent (Machine.run (n+1) c : M W Ret) := by
  rw [Machine.run]
  split
  · exact stop (by assumption)
  · exact (advance c).bind previous

/-- The induction hypothesis shared by the four mutually recursive runners. -/
structure Runners (W : World) (n : Nat) : Prop where
  call : ∀ f receiver args, Extent (Machine.call n f receiver args : M W Val)
  construct : ∀ target f args, Extent (Machine.construct n target f args : M W Val)
  converse : ∀ code cells told, Extent (Machine.converse n code cells told : M W Val)
  run : ∀ c, Extent (Machine.run n c : M W Ret)

/-- The recursion consumes one tick at each boundary. Each operation
only needs the invariant for its callbacks at the smaller bound. -/
theorem runners
    (calls : ∀ n, Runners W n → ∀ f receiver args,
      Extent (Machine.call (n+1) f receiver args : M W Val))
    (constructs : ∀ n, Runners W n → ∀ target f args,
      Extent (Machine.construct (n+1) target f args : M W Val))
    (conversations : ∀ n, Runners W n → ∀ code cells told,
      Extent (Machine.converse (n+1) code cells told : M W Val))
    (advance : ∀ n, Runners W n → ∀ c, Extent (Machine.step (hooks W n) c))
    (n : Nat) : Runners W n := by
  induction n with
  | zero =>
    constructor <;> intros <;> exact fun _ => trivial
  | succ n ih =>
    exact ⟨calls n ih, constructs n ih, conversations n ih, run_succ ih.run (advance n ih)⟩

theorem runUnits {n : Nat} (runs : ∀ c, Extent (Machine.run n c : M W Ret))
    (units : List LinkedUnit) : Extent (Machine.runUnits n units : M W Unit) := by
  induction units with
  | nil => exact pure ()
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    refine bind (inRegion id ((runs (.stmt env stmt, [])).bind ?_)) (fun _ => ih)
    intro r
    cases r <;> exact fun _ => ⟨rfl, rfl⟩

end Extent

end CoreJS.Machine

end

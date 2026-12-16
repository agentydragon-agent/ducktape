module

public import EsmSplit.CoreJS.Machine

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {α β : Type}

/-- [InitializeBinding](https://tc39.es/ecma262/#sec-declarative-environment-records-initializebinding-n-v)
and [SetMutableBinding](https://tc39.es/ecma262/#sec-declarative-environment-records-setmutablebinding-n-v-s)
can change a cell's value. In CoreJS neither operation removes the cell,
changes its mutability or makes an initialized binding uninitialized.
Allocations can grow rows within the existing regions. -/
structure Extent.Preserved (s t : State W) : Prop where
  regions : t.heap.size = s.heap.size ∧ t.cells.size = s.cells.size
  bindings : ∀ {a b}, s.cellAt a = some b →
    ∃ v, t.cellAt a = some ⟨v, b.mutable⟩ ∧ (b.value.isSome → v.isSome)

/-- Includes thrown and unknown results that carry a state. -/
def Extent (m : M W α) : Prop :=
  ∀ s, (m s).StateOutcome (Extent.Preserved s)

namespace Extent

variable {m : M W α} {s t u : State W}

theorem of_ok {a : α} (h : Extent m) (ok : m s = .ok a t) : Preserved s t := by
  have keep := h s
  rw [ok] at keep
  exact keep

/-- Effects on objects, jobs and the host can leave all binding rows intact. -/
theorem unchanged (heap : t.heap.size = s.heap.size) (cells : t.cells = s.cells) :
    Preserved s t := by
  refine ⟨⟨heap, congrArg Array.size cells⟩, ?_⟩
  intro a b has
  exact ⟨b.value, by rw [State.cellAt, cells]; exact has, id⟩

theorem Preserved.trans (first : Preserved s t) (next : Preserved t u) : Preserved s u := by
  refine ⟨⟨next.regions.1.trans first.regions.1, next.regions.2.trans first.regions.2⟩, ?_⟩
  intro a b has
  obtain ⟨_, found, live⟩ := first.bindings has
  obtain ⟨v, final, kept⟩ := next.bindings found
  exact ⟨v, final, fun h => kept (live h)⟩

theorem Preserved.outcome {r : Res W α} (first : Preserved s t) (next : r.StateOutcome (Preserved t)) :
    r.StateOutcome (Preserved s) := by
  cases r <;> first | exact trivial | exact first.trans next

theorem bind {k : α → M W β} (first : Extent m) (next : ∀ a, Extent (k a)) :
    Extent (m >>= k) := by
  intro s
  have h := first s
  rw [M.bind_apply]
  cases ran : m s <;> rw [ran] at h <;> try exact h
  case ok a t => exact Preserved.outcome h (next a t)

theorem pure (a : α) : Extent (Pure.pure a : M W α) := fun _ => unchanged rfl rfl

theorem map (f : α → β) (h : Extent m) : Extent (f <$> m) := by
  rw [map_eq_pure_bind]
  exact h.bind fun _ => pure _

theorem mapM {f : α → M W β} (each : ∀ x, Extent (f x)) (xs : List α) :
    Extent (xs.mapM f) := by
  suffices ∀ acc, Extent (List.mapM.loop f xs acc) from this []
  induction xs with
  | nil => intro acc; exact pure _
  | cons x xs ih => exact fun acc => (each x).bind fun y => ih (y :: acc)

theorem attempt (h : Extent m) : Extent (CoreJS.attempt m) := by
  intro s
  have keep := h s
  unfold CoreJS.attempt
  cases ran : m s <;> rw [ran] at keep <;> exact keep

theorem inRegion (id : Nat) (h : Extent m) : Extent (CoreJS.inRegion id m) := by
  unfold CoreJS.inRegion
  refine bind (fun _ => unchanged rfl rfl) fun _ => h.bind fun a => ?_
  exact bind (fun _ => unchanged rfl rfl) fun _ => pure a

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

theorem alloc (o : Obj) : Extent (CoreJS.alloc o : M W Addr) := by
  intro s
  unfold CoreJS.alloc
  split
  · exact unchanged (by simp [Array.set!]) rfl
  · exact unchanged rfl rfl

theorem newCell (b : Binding) : Extent (CoreJS.newCell b : M W Addr) := by
  intro s
  unfold CoreJS.newCell
  split
  · rename_i bs row
    refine ⟨⟨rfl, by simp [Array.set!]⟩, ?_⟩
    intro a old has
    have fresh : a ≠ ⟨s.region, bs.size⟩ := by
      rintro rfl
      simp [State.cellAt, row] at has
    exact ⟨old.value, by rw [cellAt_push row, ite_eq_right fresh]; exact has, id⟩
  · exact unchanged rfl rfl

theorem modifyObj (a : Addr) (f : Obj → Obj) : Extent (CoreJS.modifyObj a f : M W Unit) :=
  fun _ => unchanged (by simp) rfl

theorem setCell (a : Addr) (v : Val) : Extent (CoreJS.setCell a v : M W Unit) := by
  intro s
  change Preserved s (s.assign a v)
  refine ⟨⟨rfl, by simp [State.assign]⟩, ?_⟩
  intro c b has
  by_cases same : c = a
  · subst c
    exact ⟨some v, by rw [State.cellAt_assign_self, has]; rfl, fun _ => rfl⟩
  · exact ⟨b.value, (s.cellAt_assign_other a v c same).trans has, id⟩

theorem getNonProxyObj (a : Addr) : Extent (CoreJS.getNonProxyObj a : M W Obj) := by
  intro s
  unfold CoreJS.getNonProxyObj
  split <;> try split
  all_goals exact unchanged rfl rfl

theorem discardResult (h : Extent m) : Extent (discard m) :=
  h.bind fun _ => pure ()

theorem raiseNative (kind : NativeErrorKind) (msg : Error.NativeMessage) :
    Extent (Error.raiseNative kind msg : M W α) := by
  unfold Error.raiseNative
  split
  · exact fun _ => unchanged rfl rfl
  · exact (alloc _).bind fun _ _ => unchanged rfl rfl

theorem getState : Extent (CoreJS.getState : M W (State W)) := fun _ => unchanged rfl rfl

theorem throwVal (v : Val) : Extent (CoreJS.throwVal v : M W α) := fun _ => unchanged rfl rfl

theorem throwErr (kind : ErrorKind) (msg : String) : Extent (CoreJS.throwErr kind msg : M W α) :=
  throwVal _

theorem unknown (msg : String) : Extent (CoreJS.unknown msg : M W α) := fun _ => unchanged rfl rfl

theorem lift (result : Except Abort α) : Extent (CoreJS.lift result : M W α) := by
  match result with
  | .ok _ => exact pure _
  | .error (.error ..) => exact throwErr _ _
  | .error (.unknown _) => exact unknown _

theorem violated (id : String) : Extent (violate id : M W α) := fun _ => trivial

theorem fuel : Extent (outOfFuel : M W α) := fun _ => trivial

theorem enqueueJob (j : Job) : Extent (CoreJS.enqueueJob j : M W Unit) := fun _ => unchanged rfl rfl

theorem enqueueJobs (js : List Job) : Extent (CoreJS.enqueueJobs js : M W Unit) := fun _ => unchanged rfl rfl

theorem give (r : Ret) : Extent (Machine.give r : M W Next) := pure _

theorem mismatch : Extent (Machine.mismatch : M W α) := unknown _

/-- One compositional step. Try the operation-specific callback lemmas
before this tactic so that only the remaining control flow is split. -/
syntax "extent_step" : tactic

macro_rules
  | `(tactic| extent_step) =>
    `(tactic|
      first
      | with_reducible refine Extent.bind ?_ (fun _ => ?_)
      | with_reducible refine Extent.map _ ?_
      | with_reducible refine Extent.attempt ?_
      | with_reducible refine Extent.discardResult ?_
      | with_reducible exact Extent.pure _
      | with_reducible exact Extent.getState
      | with_reducible exact Extent.give _
      | with_reducible exact Extent.throwVal _
      | with_reducible exact Extent.throwErr _ _
      | with_reducible exact Extent.raiseNative _ _
      | with_reducible exact Extent.lift _
      | with_reducible exact Extent.unknown _
      | with_reducible exact Extent.mismatch
      | with_reducible exact Extent.violated _
      | with_reducible exact Extent.fuel
      | with_reducible exact Extent.alloc _
      | with_reducible exact Extent.newCell _
      | with_reducible exact Extent.getNonProxyObj _
      | with_reducible exact Extent.modifyObj _ _
      | with_reducible exact Extent.setCell _ _
      | with_reducible exact Extent.enqueueJob _
      | with_reducible exact Extent.enqueueJobs _
      | split)

theorem readVar (env : Env) (x : Name) : Extent (CoreJS.readVar env x : M W Val) := by
  unfold CoreJS.readVar
  repeat' extent_step

theorem newCells (bs : List (Name × Binding)) : Extent (CoreJS.newCells bs : M W (List (Name × Addr))) := by
  induction bs with
  | nil => exact pure []
  | cons pair rest ih =>
    obtain ⟨x, b⟩ := pair
    rw [CoreJS.newCells]
    repeat' first | with_reducible exact ih | extent_step

/-- At [Await](https://tc39.es/ecma262/#sec-await) the machine stops
with saved frames. Reading a statement operand may itself throw. -/
theorem stop {c : Config} {action : M W Ret} (hit : c.stop? = some action) : Extent action := by
  unfold Config.stop? at hit
  split at hit
  · rename_i finished h
    unfold Config.finished? at h
    split at h <;> cases h <;> cases hit <;> exact fun _ => unchanged rfl rfl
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
    cases r <;> exact fun _ => unchanged rfl rfl

end Extent

end CoreJS.Machine

end

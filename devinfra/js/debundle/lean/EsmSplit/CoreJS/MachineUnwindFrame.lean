module

public import EsmSplit.CoreJS.MachineExceptionFrame
public import EsmSplit.CoreJS.MachineForOfFrame

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

theorem cursorSafe_of_nodes (cursor : IteratorCursor)
    (roots : ∀ node ∈ cursor.nodes, A node) : cursor.Safe A := by
  cases cursor with
  | array a _ => exact roots _ List.mem_cons_self
  | object a next =>
    exact ⟨roots _ List.mem_cons_self, fun n hn => roots n (List.mem_cons_of_mem _ hn)⟩

/-- Abrupt array binding closes a live iterator. An exhausted guard
rethrows directly. Neither path reaches the remaining pattern. -/
theorem unwindBindElemGuard_frame (away : Away r R A) (h : Hooks W)
    (calls : CallFramed G r R cells A h.call) (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (v : Val) (hv : SafeVal A v) (env : Env) (kind : DeclKind)
    (elements : List (Option BindingPattern)) (cursor : Option IteratorCursor)
    (rest : Option BindingPattern)
    (ok : ∀ it, cursor = some it → it.Safe A) :
    ReachFrame G r R cells A (fun _ => False)
      (unwind h v (.bindElemGuard env kind elements cursor rest)) := by
  cases cursor with
  | none => exact reachFrame_errorValue v hv
  | some it =>
    simp only [unwind]
    apply (iteratorClose_reachFrame (α := Option IteratorCursor) (P := fun _ => False)
      away h.call calls (intrinsic _) (intrinsic _) intrinsic (intrinsic _) it (ok it rfl) (.error v) hv).bind
    intro _ impossible
    contradiction

/-- The only possible successors of a throw are a handler, a finalizer
remembering that throw, or a raise on the remaining stack. -/
def UnwindSafe (A : HeapNode → Prop) (stack : List Frame) (c : Config) : Prop :=
  SavedRoots A c.2 ∧
    ((∃ w, SafeVal A w ∧ c = (.raise w, stack)) ∨
      ∃ env stmt, Env.Safe A env ∧ c.1 = .stmt env stmt)

private theorem stepClose_frame (h : Hooks W) (v : Val) (f : Frame) (stack : List Frame)
    (roots : SavedRoots A stack)
    (close : ReachFrame G r R cells A (fun _ => False) (unwind h v f)) :
    ReachFrame G r R cells A (UnwindSafe A stack) (step h (.raise v, f :: stack)) := by
  have guardedClose : ReachFrame G r R cells A
      (fun c => ∃ w, SafeVal A w ∧ c = (.raise w, [])) (guarded (unwind h v f)) := by
    unfold guarded
    apply close.request
    intro result ok
    cases result with
    | ok _ => contradiction
    | error w => exact reachFrame_pure r R cells A _ ⟨w, ok, rfl⟩
  simp only [step, map_eq_pure_bind]
  apply guardedClose.bind
  rintro _ ⟨w, ok, rfl⟩
  exact reachFrame_pure r R cells A _ ⟨roots, .inl ⟨w, ok, rfl⟩⟩

private theorem weakenStep {P Q : Config → Prop} {m : M W Config}
    (s : ReachFrame G r R cells A P m) (ok : ∀ c, P c → Q c) :
    ReachFrame G r R cells A Q m := by
  refine ⟨s.replace, s.preserves, ?_⟩
  intro state access runs
  have result := s.accessible state access runs
  cases eq : m state <;> rw [eq] at result <;> simp only [Res.Accessible] at result ⊢
  case ok c _ => exact ⟨ok c result.1, result.2⟩
  all_goals exact result

theorem stepRaise_frame (away : Away r R A) (h : Hooks W)
    (calls : CallFramed G r R cells A h.call) (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (outside : ∀ a, Runs G r a.region → A (.cell a))
    (v : Val) (hv : SafeVal A v) (f : Frame) (stack : List Frame)
    (roots : SavedRoots A (f :: stack)) :
    ReachFrame G r R cells A (UnwindSafe A stack) (step h (.raise v, f :: stack)) := by
  have head : ∀ n ∈ CoreJS.Frame.nodes f, A n := fun n hn => roots n (List.mem_append_left _ hn)
  have tail : SavedRoots A stack := fun n hn => roots n (List.mem_append_right _ hn)
  cases f
  case «catch» env param handler =>
    apply weakenStep (stepCatch_frame away outside h env param handler v hv stack roots)
    rintro _ ⟨saved, (⟨localEnv, he, rfl⟩ | ⟨w, hw, rfl⟩)⟩
    · exact ⟨saved, .inr ⟨localEnv, handler, he, rfl⟩⟩
    · exact ⟨saved, .inl ⟨w, hw, rfl⟩⟩
  case «finally» env stmt =>
    apply weakenStep (stepFinally_frame h env stmt (.error v) hv stack roots)
    rintro _ ⟨rfl, he, saved⟩
    exact ⟨saved, .inr ⟨env, stmt, he, rfl⟩⟩
  case forOfTurn env kind pattern body it =>
    have ok := cursorSafe_of_nodes (A := A) it fun n hn => head n (List.mem_append_right _ hn)
    exact stepClose_frame h v _ stack tail (unwindForOfTurn_reachFrame away h calls (intrinsic _)
      (intrinsic _) intrinsic (intrinsic _) env kind pattern body it ok v hv)
  case bindElemGuard env kind elements cursor rest =>
    apply stepClose_frame h v _ stack tail
    apply unwindBindElemGuard_frame away h calls intrinsic v hv
    rintro it rfl
    exact cursorSafe_of_nodes it fun n hn =>
      head n (List.mem_append_right _ (by simpa using hn))
  all_goals exact reachFrame_pure r R cells A (Control.raise v, stack) ⟨tail, .inl ⟨v, hv, rfl⟩⟩

end CoreJS.Machine

end

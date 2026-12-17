module

public import EsmSplit.CoreJS.MachineRunFrame

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- Change only the postcondition on a normal result. Other outcomes retain their frame. -/
theorem weakenFrame {P Q : α → Prop} {m : M W α}
    (frame : ReachFrame G r R cells A P m) (pick : ∀ v, P v → Q v) :
    ReachFrame G r R cells A Q m := by
  refine ⟨frame.replace, frame.preserves, ?_⟩
  intro s access runs
  have result := frame.accessible s access runs
  cases eq : m s <;> rw [eq] at result <;> simp only [Res.Accessible] at result ⊢
  case ok v _ => exact ⟨pick v result.1, result.2⟩
  all_goals exact result

@[simp] theorem savedRoots_nil : SavedRoots A [] := by simp [SavedRoots]

@[simp] theorem savedRoots_cons {f : Frame} {fs : List Frame} :
    SavedRoots A (f :: fs) ↔ (∀ n ∈ CoreJS.Frame.nodes f, A n) ∧ SavedRoots A fs := by
  simp only [SavedRoots, List.flatMap_cons, List.mem_append]
  exact ⟨fun h => ⟨fun n hn => h n (.inl hn), fun n hn => h n (.inr hn)⟩,
    fun ⟨head, tail⟩ n hn => hn.elim (head n) (tail n)⟩

theorem pureNext_frame {control : Control} {stack : List Frame}
    (safe : ControlSafe A control) (roots : SavedRoots A stack) :
    ReachFrame G r R cells A (ConfigSafe A) (pure (control, stack) : M W Next) :=
  reachFrame_pure r R cells A _ ⟨safe, roots⟩

/-- A guard keeps the pushed frames on success and only the original tail on a throw. -/
theorem guardedOverCases_frame {P Q : Next → Prop} {m : M W Next} (tail : List Frame)
    (operation : ReachFrame G r R cells A P m)
    (normal : ∀ next, P next → Q (Next.over tail next)) (raised : ∀ v, SafeVal A v → Q (.raise v, tail)) :
    ReachFrame G r R cells A Q (Next.over tail <$> guarded m) := by
  simp only [map_eq_pure_bind, guarded, bind_assoc]
  apply operation.request
  intro result ok
  cases result with
  | ok c => simpa only [pure_bind] using reachFrame_pure r R cells A _ (normal c ok)
  | error v => simpa only [pure_bind, Next.over, List.nil_append] using reachFrame_pure r R cells A _ (raised v ok)

/-- Each typed result projection either returns its reachable payload or stops at mismatch. -/
theorem ResultSafe.val_frame {out : Ret} (safe : ResultSafe A out) :
    ReachFrame G r R cells A (SafeVal A) (out.val? : M W Val) := by
  cases out <;> first | exact reachFrame_pure r R cells A _ safe | exact reachFrame_unknown r R cells A _ _

theorem ResultSafe.vals_frame {out : Ret} (safe : ResultSafe A out) :
    ReachFrame G r R cells A (fun vs => ∀ v ∈ vs, SafeVal A v) (out.vals? : M W (List Val)) := by
  cases out <;> first | exact reachFrame_pure r R cells A _ safe | exact reachFrame_unknown r R cells A _ _

theorem ResultSafe.ref_frame {out : Ret} (safe : ResultSafe A out) :
    ReachFrame G r R cells A (fun ref => ∀ node ∈ ref.nodes, A node) (out.ref? : M W Ref) := by
  cases out <;> first | exact reachFrame_pure r R cells A _ safe | exact reachFrame_unknown r R cells A _ _

theorem ResultSafe.flow_frame {out : Ret} (safe : ResultSafe A out) :
    ReachFrame G r R cells A (FlowSafe A) (out.flow? : M W Flow) := by
  cases out <;> first | exact reachFrame_pure r R cells A _ safe | exact reachFrame_unknown r R cells A _ _

theorem ResultSafe.keys_frame {out : Ret} (safe : ResultSafe A out) :
    ReachFrame G r R cells A (fun _ => True) (out.keys? : M W (List (Bool × PropertyKey))) := by
  cases out <;> first | exact reachFrame_pure r R cells A _ safe | exact reachFrame_unknown r R cells A _ _

theorem ResultSafe.unit_frame {out : Ret} (safe : ResultSafe A out) :
    ReachFrame G r R cells A (fun _ => True) (out.unit? : M W Unit) := by
  cases out <;> first | exact reachFrame_pure r R cells A _ safe | exact reachFrame_unknown r R cells A _ _

/-- The expression hook runs at the smaller invocation bound and with its actual capture cells. -/
theorem hooksExpr_frame {n : Nat}
    (execute : ∀ c, ConfigSafe A c → ReachFrame G r R cells A (ResultSafe A) (run (W := W) n c))
    (env : Env) (e : Expr) (safe : Env.Safe A env) :
    ReachFrame G r R cells A (SafeVal A) ((hooks W n).expr env e) :=
  (execute (.expr env e, []) ⟨safe, savedRoots_nil⟩).bind fun _ ok => ok.val_frame

end CoreJS.Machine

end

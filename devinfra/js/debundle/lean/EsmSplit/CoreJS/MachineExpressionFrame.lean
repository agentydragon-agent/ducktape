module

public import EsmSplit.CoreJS.ExpressionFrame
public import EsmSplit.CoreJS.Machine

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- A computed super assignment keeps its raw key and original receiver. -/
theorem resumeTargetSuperKey_reachFrame (away : Away r R A) (h : Hooks W)
    (env : Env) (safe : Env.Safe A env) (key : Val) (hk : SafeVal A key) :
    ReachFrame G r R cells A (fun c => ∃ home parent, env.home = some home ∧
      RefSafe A (.superProp home parent env.this key) ∧
      c = (.ret (.ref (.superProp home parent env.this key)), []))
      (resume h (.val key) (.targetSuperKey env)) := by
  have ref := reachFrame_makeSuperRef_of (W := W) (cells := cells) away safe hk
    (P := fun ref => ∃ home parent, env.home = some home ∧ RefSafe A ref ∧
      ref = .superProp home parent env.this key)
    (fun home parent found ok => ⟨home, parent, found, ok, rfl⟩)
  apply ref.bind
  rintro _ ⟨home, parent, found, ok, rfl⟩
  exact reachFrame_pure r R cells A _ ⟨home, parent, found, ok, rfl⟩

/-- A read returns the result of the getter directly. -/
theorem resumeSuperGetKey_reachFrame (away : Away r R A) (h : Hooks W)
    (call : CallFramed G r R cells A h.call) (env : Env) (safe : Env.Safe A env) (key : Val) :
    ReachFrame G r R cells A (fun c => ∃ v, SafeVal A v ∧ c = (.ret (.val v), []))
      (resume h (.val key) (.superGetKey env)) := by
  apply (reachFrame_getSuperProp away h.call call env safe key).bind
  intro v hv
  exact reachFrame_pure r R cells A _ ⟨v, hv, rfl⟩

/-- A super call evaluates the arguments with the looked-up callee and the
original receiver saved together in the pending call frame. -/
theorem resumeSuperCallKey_reachFrame (away : Away r R A) (h : Hooks W)
    (call : CallFramed G r R cells A h.call) (env : Env) (safe : Env.Safe A env)
    (key : Val) (args : List Expr) :
    ReachFrame G r R cells A (fun c => ∃ f, SafeVal A f ∧ SafeVal A env.this ∧
      c = (.args env args, [.callArgs f env.this]))
      (resume h (.val key) (.superCallKey env args)) := by
  apply (reachFrame_getSuperProp away h.call call env safe key).bind
  intro f hf
  exact reachFrame_pure r R cells A _ ⟨f, hf, safe.this, rfl⟩

/-- The left operand either survives as the result or gives way to the
right expression in its original environment, with no pending frame. -/
theorem resumeLogicalLeft_reachFrame (h : Hooks W) (env : Env) (op : LogOp)
    (rhs : Expr) (x : Val) (safe : SafeVal A x) :
    ReachFrame G r R cells A (fun c => (SafeVal A x ∧ c = (.ret (.val x), [])) ∨
      c = (.expr env rhs, []))
      (resume h (.val x) (.logicalLeft env op rhs)) := by
  apply (reachFrame_shortCircuits op x).bind
  intro stop _
  cases stop
  · exact reachFrame_pure r R cells A _ (.inr rfl)
  · exact reachFrame_pure r R cells A _ (.inl ⟨safe, rfl⟩)

end CoreJS.Machine

end

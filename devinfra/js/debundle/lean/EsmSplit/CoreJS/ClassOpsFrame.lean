module

public import EsmSplit.CoreJS.ObjectOpsFrame
public import EsmSplit.CoreJS.Runtime.ClassOps

@[expose] public section

/-! Reachability of the operations shared by class evaluation and the machine. -/

namespace CoreJS

variable {W : World}

theorem reachFrame_isConstructor {r R cells A} (away : Away r R A) (v : Val) (hv : SafeVal A v) :
    ReachFrame G r R cells A (fun _ => True) (isConstructor v : M W Bool) := by
  have yes := reachFrame_pure (W := W) (G := G) r R cells A (P := fun _ => True) true trivial
  have no := reachFrame_pure (W := W) (G := G) r R cells A (P := fun _ => True) false trivial
  cases v <;> simp only [isConstructor] <;> try exact no
  case host name =>
    split
    · exact yes
    · exact reachFrame_unknown r R cells A _ _
  case obj a =>
    apply (reachFrame_getNonProxyObj away (safeVal_obj.1 hv)).bind
    intro o _
    cases h : o.code with
    | none => exact no
    | some code =>
      cases code with
      | derived
      | derivedFields
      | derivedBody => exact yes
      | closure f env fields => exact reachFrame_pure r R cells A _ trivial
      | host name =>
        simp only []
        split
        · exact no
        · split
          · exact yes
          · exact reachFrame_unknown r R cells A _ _
      | «opaque» code part cells ctor => exact reachFrame_pure r R _ A ctor trivial
      | awaitResume | awaitContinuation => exact no

theorem reachFrame_constructorLink {r R cells A} (away : Away r R A) (proto c : Addr)
    (hp : A (.obj proto)) (hc : A (.obj c)) :
    ReachFrame G r R cells A (fun _ => True)
      (initializeObj proto fun o =>
          { o with props := [("constructor", .data (.obj c) true false true)] } :
        M W Unit) := by
  apply reachFrame_initializeObj away proto hp
  intro o node hn
  simp [Obj.nodes, Property.nodes, Val.nodes] at hn ⊢
  rcases hn with h | rfl | h | h
  · exact Or.inl (Or.inl h)
  · exact Or.inr hc
  · exact Or.inl (Or.inr (Or.inr (Or.inl h)))
  · exact Or.inl (Or.inr (Or.inr (Or.inr h)))

theorem reachFrame_constructorCode {r R cells A} (away : Away r R A) (c : Addr)
    (hc : A (.obj c)) (code : Code) (safe : ∀ node ∈ code.nodes, A node) :
    ReachFrame G r R cells A (fun _ => True)
      (modifyObj c fun o => { o with code := some code } : M W Unit) := by
  refine reachFrame_modifyObj away c hc (fun o => { o with code := some code }) ?_ (fun _ _ => rfl) (fun _ _ => ⟨rfl, rfl, rfl, rfl⟩)
  intro o node hn
  simp [Obj.nodes] at hn ⊢
  rcases hn with h | h | h | h
  · exact Or.inl (Or.inl h)
  · exact Or.inl (Or.inr (Or.inl h))
  · exact Or.inr (safe _ h)
  · exact Or.inl (Or.inr (Or.inr (Or.inr h)))

theorem reachFrame_staticInitializers {r R cells A} (away : Away r R A)
    (eval : Expr → M W Val) (framed : ∀ e, ReachFrame G r R cells A (SafeVal A) (eval e)) (c : Addr)
    (hc : A (.obj c)) (plan : List (Option PropertyKey × Expr)) :
    ReachFrame G r R cells A (fun _ => True) (evalStaticInitializers eval c plan) := by
  induction plan with
  | nil => exact reachFrame_pure r R cells A () trivial
  | cons step steps ih =>
    rcases step with ⟨key, init⟩
    apply (framed init).bind
    intro value hv
    cases key with
    | some key => exact (reachFrame_createData away hc key value hv).bind fun _ _ => ih
    | none => exact ih

private theorem reachFrame_classParentsNonNull {r R cells A} (away : Away r R A) (call : Call W)
    (framed : CallFramed G r R cells A call) (root : A (.obj objectProto))
    (arrayRoot : A (.obj arrayProto)) (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (base : Val)
    (safe : SafeVal A base) :
    ReachFrame G r R cells A (fun p => A (.obj p.1) ∧ ∀ a ∈ p.2, A (.obj a))
      (classParentsNonNull call base) := by
  unfold classParentsNonNull
  apply (reachFrame_isConstructor away base safe).bind
  intro succeeds _
  cases succeeds
  · exact reachFrame_typeError _
  · apply (reachFrame_getProp away call framed root arrayRoot intrinsic base (.str "prototype") safe).bind
    intro proto hproto
    let coerceParent : Val → M W (Option Addr)
      | .null => pure none
      | .obj a => pure (some a)
      | .host _ => unknown "host superclass prototype"
      | _ => throwErr .type "superclass prototype is not an object or null"
    have parent : ReachFrame G r R cells A (fun p => ∀ a ∈ p, A (.obj a)) (coerceParent proto) := by
      cases proto
      case null => exact reachFrame_pure r R cells A none (fun _ hn => by cases hn)
      case obj a =>
        exact
          reachFrame_pure r R cells A (some a)
            (fun _ hm => by
              cases hm; exact safeVal_obj.1 hproto)
      case host name => exact reachFrame_unknown r R cells A _ _
      all_goals exact reachFrame_typeError _
    have finishFrame (pp : Option Addr) (hp : ∀ a ∈ pp, A (.obj a)) :
      ReachFrame G r R cells A (fun p => A (.obj p.1) ∧ ∀ a ∈ p.2, A (.obj a)) (finishClassParents (W := W) base pp) := by
      cases base <;> simp only [finishClassParents]
      case obj a => exact reachFrame_pure r R cells A (a, pp) ⟨safeVal_obj.1 safe, hp⟩
      case host name =>
        repeat' first
          | exact reachFrame_pure r R cells A _ ⟨intrinsic _, hp⟩
          | exact reachFrame_unknown r R cells A _ _
          | split
      all_goals exact reachFrame_unknown r R cells A _ _
    cases proto <;> exact parent.bind finishFrame

theorem reachFrame_classParents {r R cells A} (away : Away r R A) (call : Call W)
    (framed : CallFramed G r R cells A call) (objectRoot : A (.obj objectProto))
    (arrayRoot : A (.obj arrayProto))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (functionRoot : A (.obj functionProto)) (base : Val) (safe : SafeVal A base) :
    ReachFrame G r R cells A (fun p => A (.obj p.1) ∧ ∀ a ∈ p.2, A (.obj a))
      (classParents call base) := by
  have nonNull := reachFrame_classParentsNonNull away call framed objectRoot arrayRoot intrinsic base safe
  cases base
  case null =>
    exact
      reachFrame_pure r R cells A (functionProto, (none : Option Addr))
        ⟨functionRoot, fun _ h => by cases h⟩
  all_goals exact nonNull

theorem derivedCtorCode_safe {A : HeapNode → Prop} {env : Env}
    (safe : Env.Safe A env) (ctor : Option (List Stmt × SuperCall × Func))
    (fields : List (PropertyKey × Expr)) :
    ∀ node ∈ (derivedCtorCode env ctor fields).1.nodes, A node := by
  cases ctor with
  | none =>
    cases fields with
    | nil => simp [derivedCtorCode, Code.nodes]
    | cons f fs => exact safe.capture _
  | some parts =>
    rcases parts with ⟨before, args, body⟩
    exact safe.capture _

end CoreJS

end

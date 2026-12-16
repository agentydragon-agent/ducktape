module

public import EsmSplit.CoreJS.MachineRunFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r n : Nat} {R : Addr → Prop} {A : HeapNode → Prop}
  {env : Env}

/-- An entry step that just transfers control may retain references both
in its new control and in the pending evaluation contexts. -/
private theorem push {c : Control} {k : List Frame} (safe : Control.Safe A c)
    (stack : ∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node) :
    ReachFrame G r R [] A (Config.Safe A) (pure (c, k) : M W Next) :=
  reachFrame_pure r R [] A _ ⟨safe, stack⟩

private theorem done {result : Ret} (safe : Ret.Safe A result) :
    ReachFrame G r R [] A (Config.Safe A) (give result : M W Next) :=
  push (c := .ret result) safe (by simp)

theorem enter_args_reachFrame {es : List Expr} (safe : Control.Safe A (.args env es)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.args env es)) := by
  cases es with
  | nil => exact done (by simp [Ret.Safe])
  | cons e es =>
    simp only [enter]
    cases e.argument
    exact push safe (by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using safe)

theorem enter_target_reachFrame {t : Target} (safe : Control.Safe A (.target env t)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.target env t)) := by
  cases t <;> simp only [enter]
  all_goals first
    | exact done (by simp [Ret.Safe, Ref.nodes])
    | exact push safe (by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using safe)

theorem enter_props_reachFrame {a : Addr} {ps : List PropDef}
    (safe : Control.Safe A (.props env a ps)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.props env a ps)) := by
  obtain ⟨he, ha⟩ := safe
  cases ps with
  | nil => exact done trivial
  | cons p ps =>
    cases p <;> simp only [enter] <;> refine push he ?_
    all_goals simp [CoreJS.Frame.nodes] <;> grind [Env.Safe]

theorem enter_members_reachFrame {proto c : Addr} {ms : List ClassMember}
    (safe : Control.Safe A (.members env proto c ms)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.members env proto c ms)) := by
  obtain ⟨he, hp, hc⟩ := safe
  cases ms with
  | nil => exact done trivial
  | cons m ms =>
    cases m <;> simp only [enter] <;> apply push
    all_goals simp [Control.Safe, CoreJS.Frame.nodes, he, hp, hc] <;> grind [Env.Safe]

theorem enter_fields_reachFrame {a : Addr} {fs : List (PropertyKey × Expr)}
    (safe : Control.Safe A (.fields env a fs)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.fields env a fs)) := by
  obtain ⟨he, ha⟩ := safe
  cases fs with
  | nil => exact done trivial
  | cons field fs =>
    cases field
    refine push he ?_
    simp [CoreJS.Frame.nodes]
    grind [Env.Safe]

/-- [ChainEvaluation](https://tc39.es/ecma262/#sec-optional-chains-runtime-semantics-chainevaluation)
retains both the function and its receiver for a call. A skipped tail
can drop both, but cannot acquire new references. -/
theorem enter_chain_reachFrame {steps : List (ChainStep Expr)} {v receiver : Val} {shorted : Bool}
    (safe : Control.Safe A (.chain env steps v receiver shorted)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.chain env steps v receiver shorted)) := by
  obtain ⟨he, hv, hr⟩ := safe
  cases steps with
  | nil => exact done hv
  | cons step steps =>
    cases step <;> cases shorted <;> simp only [enter]
    case guard.false =>
      apply (reachFrame_lift (shortCircuits .nullish v W.hostObject) (P := fun _ => True)
        fun _ _ => trivial).bind
      intro keep _
      split
      · exact push ⟨he, hv, hr⟩ (by simp)
      · exact push ⟨he, by simp [SafeVal, Val.nodes], by simp [SafeVal, Val.nodes]⟩ (by simp)
    all_goals
      apply push
      · simp [Control.Safe, he, hv, hr]
      · simp [CoreJS.Frame.nodes] <;> grind [Env.Safe, SafeVal]

/-- [ClassDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-classdefinitionevaluation)
for a base class begins by allocating the prototype and the constructor.
The constructor closes over its home object and the class's free bindings.
Member keys and static initialization run in later steps. -/
private theorem baseClassStart_reachFrame (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (safe : Env.Safe A env)
    (name : DisplayName) (ctor : Func) (members : List ClassMember) :
    ReachFrame G r R [] A (fun (proto, c, closed) =>
      A (.obj proto) ∧ A (.obj c) ∧ Env.Safe A closed)
      (baseClassStart env name ctor members : M W _) := by
  unfold baseClassStart
  apply (reachFrame_alloc _ ?_ objects).bind
  · intro proto hp
    have closed := Env.Safe.capture (Env.Safe.setHome safe (some proto) (by simpa))
      (ctor.free ++ freeMembers members)
    apply (reachFrame_alloc _ ?_ objects).bind
    · intro c hc
      apply (reachFrame_initializeObj away proto hp _ ?_).bind
      · exact fun _ _ => reachFrame_pure r R [] A _ ⟨hp, hc, closed⟩
      · intro o node hn
        simp [Obj.nodes, Property.nodes, Val.nodes] at hn ⊢
        rcases hn with h | rfl | h | h
        · exact Or.inl (Or.inl h)
        · exact Or.inr hc
        · exact Or.inl (Or.inr (Or.inr (Or.inl h)))
        · exact Or.inl (Or.inr (Or.inr (Or.inr h)))
    · intro node h
      cases name <;> simp [Obj.nodes, DisplayName.property, Property.nodes, Val.nodes, Code.nodes] at h
      all_goals
        rcases h with rfl | rfl | capture
        · exact intrinsic _
        · exact hp
        · exact closed node capture
  · simpa [Obj.nodes] using (show A (.obj objectProto) from intrinsic _)

theorem enter_expr_reachFrame (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (bindings : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) {e : Expr} (safe : Control.Safe A (.expr env e)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.expr env e)) := by
  change Env.Safe A env at safe
  have errors : NativeErrorsFramed W G r R [] A := nativeErrorsFramed objects intrinsic
  cases e
  case var x =>
    exact (reachFrame_readVar away errors env x safe).bind fun _ hv => done hv
  case this => exact done safe.this
  case regexp data =>
    have edges : ∀ node ∈ (regexpObject data).nodes, A node := by
      simpa [regexpObject, Obj.nodes, Property.nodes, Val.nodes] using
        (show A (.obj regexpProto) from intrinsic _)
    exact (reachFrame_alloc _ edges objects).bind fun _ ha => done (safeVal_obj.2 ha)
  case func f =>
    have root (kind : FuncKind) : A (.obj kind.instanceProto) := by
      cases kind <;> exact intrinsic _
    have fn (g : Func) : A (.obj g.intrinsicProto) := by
      unfold Func.intrinsicProto
      cases g.kind <;> exact intrinsic _
    exact (reachFrame_makeFunc away bindings root fn (fun o ok => reachFrame_alloc o ok objects)
      env safe f).bind fun _ hv => done hv
  case obj ps =>
    apply (reachFrame_alloc { proto := some objectProto, props := [] } ?_ objects).bind
    · exact fun _ ha => push ⟨safe, ha⟩ (by simp [CoreJS.Frame.nodes, ha])
    · simpa [Obj.nodes] using (show A (.obj objectProto) from intrinsic _)
  case spreadArg => exact reachFrame_unknown _ _ _ _ _ _
  case cls name self ctor members =>
    apply (reachFrame_selfScope away bindings env self name.spelling safe).bind
    intro inner hi
    apply (baseClassStart_reachFrame away objects intrinsic hi name ctor members).bind
    rintro ⟨proto, c, closed⟩ ⟨hp, hc, hclosed⟩
    apply push
    · exact ⟨hi, hp, hc⟩
    · simp [CoreJS.Frame.nodes]
      grind [Env.Safe]
  case derived name self parent members ctor =>
    apply (reachFrame_selfScope away bindings env self name.spelling safe).bind
    intro inner hi
    exact push hi (by simpa [CoreJS.Frame.nodes] using hi)
  case unary op input =>
    cases op
    case typeof =>
      cases input
      case var x =>
        simp only [enter]
        split
        · exact done (by simp [Ret.Safe, SafeVal, Val.nodes])
        · apply (reachFrame_readVar away errors env x safe).bind
          intro v hv
          rw [← bind_assoc]
          exact (reachFrame_unop away .typeof v hv).bind fun _ ok => done ok
      all_goals exact push safe (by simp [CoreJS.Frame.nodes])
    all_goals exact push safe (by simp [CoreJS.Frame.nodes])
  all_goals simp only [enter]
  all_goals first
    | exact done (by simp [Ret.Safe, SafeVal, Val.nodes])
    | exact push safe (by simp [CoreJS.Frame.nodes] <;> exact safe)

end CoreJS.Machine

end

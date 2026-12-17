module

public import EsmSplit.CoreJS.ExpressionFrame
public import EsmSplit.CoreJS.MachineInvocationFrame
public import EsmSplit.CoreJS.MachineOpaqueFrame
public import EsmSplit.CoreJS.ObjectFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {A : HeapNode → Prop}

/-- A successful iterator step leaves both the binding operand and the next guard safe. -/
private theorem bindingStep {step : Option (Val × IteratorCursor)} (ok : IteratorStepSafe A step) :
    SafeVal A ((step.map Prod.fst).getD .undef) ∧
      ∀ it, step.map Prod.snd = some it → it.Safe A := by
  rcases step with _ | ⟨v, it⟩
  · simp [SafeVal, Val.nodes]
  · exact ⟨ok.1, fun _ eq => Option.some.inj eq ▸ ok.2⟩

private theorem cursorNodes {cursor : Option IteratorCursor}
    (ok : ∀ it, cursor = some it → it.Safe A) :
    ∀ n ∈ cursor.toList.flatMap IteratorCursor.nodes, A n := by
  cases cursor with
  | none => simp
  | some it =>
    have safe := ok it rfl
    cases it <;> simpa [IteratorCursor.nodes, IteratorCursor.Safe, SafeVal] using safe

local macro "entryDone" : tactic => `(tactic| (
  apply pureNext_frame
  all_goals simp [ControlSafe, ResultSafe, CoreJS.Frame.nodes, FlowSafe,
    Ref.nodes, SafeVal, Val.nodes, List.forall_mem_append, -List.mem_append]
  all_goals repeat' first | assumption | apply And.intro))

set_option maxHeartbeats 1600000 in
/-- Entry uses only the smaller invocation frames. All newly pushed roots
and the next instruction stay in the same envelope, including on reentry. -/
theorem enter_frame (k : Nat) (prev : MachineFramed W G r R A k)
    (away : Away r R A) (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cell : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (inner : List (Option Addr)) (roots : ∀ a, some a ∈ inner → A (.cell a))
    (control : Control) (safe : ControlSafe A control) :
    ReachFrame G r R inner A (ConfigSafe A) (enter (hooks W k) control) := by
  have instances (kind : FuncKind) : A (.obj kind.instanceProto) := by
    cases kind <;> exact intrinsic _
  have functions (f : Func) : A (.obj f.intrinsicProto) := by
    unfold Func.intrinsicProto
    cases f.kind <;> exact intrinsic _
  have allocate (o : Obj) (ho : ∀ n ∈ o.nodes, A n) :=
    reachFrame_alloc (W := W) (R := R) (cells := inner) o ho objects
  have calls : CallFramed G r R inner A (hooks W k).call := prev.calls inner roots
  have read := reachFrame_readVar away (nativeErrorsFramed (W := W) (cells := inner) objects intrinsic)
  have step := iteratorStep_reachFrame away _ calls (intrinsic _) (intrinsic _) intrinsic
  cases control <;> simp only [ControlSafe] at safe
  case expr env e =>
    cases e
    case cls name self ctor members =>
      simp only [enter]
      apply (reachFrame_selfScope away cell env self name.spelling safe).bind
      intro localEnv ok
      apply (baseClassStart_frame away objects (intrinsic _) (intrinsic _) localEnv ok name ctor members).bind
      rintro ⟨p, c, closed⟩ ⟨hp, hc, he⟩
      entryDone
    case derived =>
      simp only [enter]
      apply (reachFrame_selfScope away cell env _ _ safe).bind
      intro e he
      entryDone
    case regexp data =>
      have edges : ∀ n ∈ (regexpObject data).nodes, A n := by
        simpa [regexpObject, Obj.nodes, Property.nodes, Val.nodes] using
          (show A (.obj regexpProto) from intrinsic _)
      exact (allocate _ edges).bind fun _ _ => by entryDone
    case obj =>
      exact (allocate { proto := some objectProto, props := [] }
        (by simpa [Obj.nodes] using (show A (.obj objectProto) from intrinsic _))).bind fun _ _ => by entryDone
    case var => exact (read env _ safe).bind fun _ _ => by entryDone
    case func f =>
      exact (reachFrame_makeFunc away cell instances functions allocate env safe f).bind fun _ _ => by entryDone
    case this =>
      have := safe.this
      entryDone
    case spreadArg => exact reachFrame_unknown r R inner A _ _
    case unary op a =>
      cases op <;> try entryDone
      cases a <;> try entryDone
      simp only [enter]
      split
      · entryDone
      apply (read env _ safe).bind
      intro v hv
      rw [← bind_assoc]
      exact (reachFrame_unop away .typeof v hv).bind fun _ _ => by entryDone
    all_goals entryDone
  case stmt env s =>
    have block := reachFrame_enterBlock away cell instances functions allocate env safe
    cases s
    case «opaque» code decls funs free action =>
      have opaqueEntry := enterOpaque_reachFrame (cells := inner) away objects (intrinsic _) (intrinsic _)
        (hooks W k) prev.conversation env code decls funs free action safe
      apply weakenFrame opaqueEntry
      rintro _ rfl
      simp [ConfigSafe, ControlSafe, ResultSafe, FlowSafe]
    all_goals simp only [enter]
    all_goals first | entryDone | (apply (block _).bind; intro e he; entryDone)
  case bind env kind pattern v =>
    obtain ⟨he, hv⟩ := safe
    cases pattern <;> simp only [enter]
    case name x =>
      split <;> first
        | exact (reachFrame_writeVar away env x v he hv).bind fun _ _ => by entryDone
        | exact (reachFrame_initVar away env x v he hv).bind fun _ _ => by entryDone
    case array =>
      apply (getIterator_reachFrame away _ calls (intrinsic _) (intrinsic _) intrinsic (intrinsic _) v hv).bind
      intro it hit
      entryDone
    all_goals split <;> first | exact reachFrame_typeError _ | entryDone
  case bindElems env kind patterns cursor rest =>
    obtain ⟨he, hc⟩ := safe
    cases patterns with
    | nil => entryDone
    | cons p ps =>
      have optional : ReachFrame G r R inner A (IteratorStepSafe A)
          (cursor.elim (pure none) (fun it => iteratorStep (hooks W k).call it p.isSome)) := by
        cases cursor with
        | none => exact reachFrame_pure r R inner A none trivial
        | some it => exact step it _ (hc it rfl)
      simp only [enter]
      apply optional.bind
      intro result ok
      obtain ⟨hv, hn⟩ := bindingStep ok
      cases p <;> entryDone
      · simpa using hn
      · simpa using cursorNodes hn
  case bindRest env kind cursor rest =>
    obtain ⟨he, hc⟩ := safe
    cases rest with
    | none =>
      cases cursor with
      | none => entryDone
      | some it =>
        apply (iteratorClose_reachFrame (P := fun _ => True) away _ calls (intrinsic _) (intrinsic _)
          intrinsic (intrinsic _) it (hc it rfl) (.ok ()) trivial).bind
        intro _ _
        entryDone
    | some p =>
      have collect : ReachFrame G r R inner A (fun vs => ∀ v ∈ vs, SafeVal A v)
          (cursor.elim (pure []) (collectIterator (hooks W k).call k)) := by
        cases cursor with
        | none => exact reachFrame_pure r R inner A [] (by simp)
        | some it =>
          exact collectIterator_reachFrame away _ calls (intrinsic _) (intrinsic _) intrinsic k it (hc it rfl)
      simp only [enter]
      apply collect.bind
      intro vs hvs
      exact (allocate _ (literalArray_nodes (intrinsic _) vs hvs)).bind fun _ _ => by entryDone
  case forOfNext env kind pattern body it =>
    obtain ⟨he, hi⟩ := safe
    apply (step it true hi).bind
    rintro (_ | ⟨v, next⟩) ok
    · entryDone
    obtain ⟨hv, hn⟩ := ok
    entryDone
    simpa using cursorNodes (A := A) (cursor := some next) (by simpa)
  case forOfTurn =>
    obtain ⟨he, hv⟩ := safe
    simp only [enter]
    apply (reachFrame_enterBlock away cell instances functions allocate _ he _).bind
    intro e ok
    entryDone
  case chain env steps v recv skip =>
    obtain ⟨he, hv, hr⟩ := safe
    cases steps with
    | nil => entryDone
    | cons s ss =>
      cases s <;> cases skip <;> try entryDone
      apply (reachFrame_shortCircuits .nullish v).bind
      intro test _
      cases test <;> entryDone
  case args env es => cases es <;> simp only [enter] <;> entryDone
  case target env t => cases t <;> entryDone
  case props env a ps =>
    obtain ⟨_, _⟩ := safe
    rcases ps with _ | ⟨p, _⟩
    · entryDone
    cases p <;> entryDone
  case members env proto c ms =>
    obtain ⟨_, _, _⟩ := safe
    rcases ms with _ | ⟨m, _⟩
    · entryDone
    cases m <;> entryDone
  case fields env a fs =>
    obtain ⟨_, _⟩ := safe
    rcases fs with _ | ⟨⟨_, _⟩, _⟩ <;> entryDone
  case bindProps env kind ps v =>
    obtain ⟨_, _⟩ := safe
    rcases ps with _ | ⟨⟨_, _⟩, _⟩ <;> entryDone
  case stmts env ss => cases ss <;> entryDone
  case loop => simp only [enter]; split <;> entryDone
  all_goals exact pureNext_frame safe savedRoots_nil

end CoreJS.Machine

end

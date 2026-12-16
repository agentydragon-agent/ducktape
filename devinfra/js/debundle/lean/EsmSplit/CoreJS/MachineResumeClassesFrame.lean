module

public import EsmSplit.CoreJS.MachineResumeStep
import EsmSplit.CoreJS.ClassOpsFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}
  {n : Nat}

/-- [ClassDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-classdefinitionevaluation):
both constructor forms initialize the inner binding before running the
static fields and blocks, with the constructor as receiver and home. -/
private theorem finish (away : Away r R A) (runs : RunFrame W G r R A n)
    {env : Env} (safe : Env.Safe A env) (name : DisplayName) (self : Bool)
    {c : Addr} (hc : A (.obj c)) (plan : List (Option PropertyKey × Expr)) :
    ReachFrame G r R [] A (SafeVal A) (do
      initSelf env self name.spelling (.obj c)
      evalStaticInitializers ((hooks W n).expr {env with this := .obj c, home := some c}) c plan
      pure (.obj c)) := by
  apply (reachFrame_initSelf away env self name.spelling (.obj c) safe (safeVal_obj.2 hc)).bind
  intro _ _
  have localEnv := (safe.setThis (safeVal_obj.2 hc)).setHome (some c) (by simpa)
  apply (reachFrame_staticInitializers away _ ?_ c hc plan).bind
  · exact fun _ _ => reachFrame_pure r R [] A _ (safeVal_obj.2 hc)
  · intro e
    exact (runs (.expr _ e, []) ⟨localEnv, by simp⟩).bind fun _ hr => hr.valFramed

/-- Resume the modeled class definition and instance field frames. The
saved environment, class and prototype are roots of the continuation.
Computed keys carry no heap edges. -/
theorem resumeClasses_reachFrame (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (bindings : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (inv : InvocationFrames W G r R A n)
    (runs : RunFrame W G r R A n) : ResumeFramed W G r R A n .classes := by
  intro result frame family safe roots
  cases frame <;> simp only [resumeFamily, reduceCtorEq] at family
  case baseClassMembers env name self ctor members c closed =>
    have he : Env.Safe A env := fun node h => roots node (by simp [CoreJS.Frame.nodes, h])
    have hc := roots (.obj c) (by simp [CoreJS.Frame.nodes])
    have hclosed : Env.Safe A closed := fun node h => roots node (by simp [CoreJS.Frame.nodes, h])
    simp only [resume, baseClassFinish]
    apply safe.keysFramed.bind
    intro keys _
    refine ReachFrame.bind (P := SafeVal A) ?_ fun v hv => give_reachFrame (result := .val v) hv
    apply (reachFrame_constructorCode away c hc (.closure ctor closed _) hclosed).bind
    exact fun _ _ => finish away runs he name self hc _
  case derivedParent env name self members ctor =>
    have he : Env.Safe A env := roots
    simp only [resume, derivedClassStart]
    apply safe.valFramed.bind
    intro base hb
    apply (reachFrame_classParents away _ inv.calls (intrinsic _) (intrinsic _) intrinsic (intrinsic _) base hb).bind
    intro parents guard
    apply ReachFrame.bind (P := fun p => A (.obj p.1) ∧ A (.obj p.2.1) ∧ Env.Safe A p.2.2)
    · apply (reachFrame_alloc _ ?_ objects).bind
      · intro proto hp
        have ctorSafe := he.setHome (some proto) (by simpa)
        apply (reachFrame_alloc _ ?_ objects).bind
        · intro c hc
          apply (reachFrame_constructorLink away proto c hp hc).bind
          exact fun _ _ => reachFrame_pure r R [] A _ ⟨hp, hc, ctorSafe⟩
        · intro node h
          cases name <;> simp [Obj.nodes, DisplayName.property, Property.nodes, Val.nodes] at h
          all_goals
            rcases h with rfl | rfl | capture
            · exact guard.1
            · exact hp
            · exact derivedCtorCode_safe ctorSafe ctor [] node (by simpa [derivedCtorCode] using capture)
      · intro node h
        simp [Obj.nodes] at h
        obtain ⟨p, hp, rfl⟩ := h
        exact guard.2 p hp
    · rintro ⟨proto, c, ctorEnv⟩ ⟨hp, hc, hctor⟩
      apply reachFrame_pure
      refine ⟨⟨he, hp, hc⟩, ?_⟩
      intro node h
      simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes,
        List.mem_append, List.mem_singleton] at h
      rcases h with (h | rfl) | h
      · exact he node h
      · exact hc
      · exact hctor node h
  case derivedMembers env name self members ctor c ctorEnv =>
    have he : Env.Safe A env := fun node h => roots node (by simp [CoreJS.Frame.nodes, h])
    have hc := roots (.obj c) (by simp [CoreJS.Frame.nodes])
    have hctor : Env.Safe A ctorEnv := fun node h => roots node (by simp [CoreJS.Frame.nodes, h])
    simp only [resume, derivedClassFinish]
    apply safe.keysFramed.bind
    intro keys _
    refine ReachFrame.bind (P := SafeVal A) ?_ fun v hv => give_reachFrame (result := .val v) hv
    split
    · exact (reachFrame_pure (P := fun _ => True) r R [] A () trivial).bind fun _ _ =>
        finish away runs he name self hc _
    · exact (reachFrame_constructorCode away c hc _ (derivedCtorCode_safe hctor ctor _)).bind
        fun _ _ => finish away runs he name self hc _
  case memberKey env proto c m ms =>
    have he : Env.Safe A env := fun node h => roots node (by simp [CoreJS.Frame.nodes, h])
    have hp := roots (.obj proto) (by simp [CoreJS.Frame.nodes])
    have hc := roots (.obj c) (by simp [CoreJS.Frame.nodes])
    have home (static : Bool) : A (.obj (if static then c else proto)) := by
      cases static <;> assumption
    simp only [resume]
    apply safe.valFramed.bind
    intro raw _
    apply (reachFrame_toKey r R [] A raw).bind
    intro key _
    have next (field : Option (Bool × PropertyKey)) :
        ReachFrame G r R [] A (Config.Safe A)
          (pure (.members env proto c ms, [.membersCons field]) : M W Next) :=
      reachFrame_pure r R [] A _ ⟨⟨he, hp, hc⟩, by simp [CoreJS.Frame.nodes]⟩
    have make (e : Env) (safe : Env.Safe A e) (f : Func) (name : DisplayName) :=
      reachFrame_makeFunc (W := W) (cells := []) away bindings
        (fun kind => by cases kind <;> exact intrinsic _)
        (fun f => by unfold Func.intrinsicProto; cases f.kind <;> exact intrinsic _)
        (fun o ho => reachFrame_alloc o ho objects) e safe f name
    cases m with
    | field static _ _ => rw [pure_bind]; exact next _
    | staticBlock _ =>
      apply ReachFrame.bind (P := fun _ => True)
      · exact reachFrame_unknown r R [] A _ _
      · exact fun field _ => next field
    | method static _ f | getter static _ f | setter static _ f =>
      apply (reachFrame_makeClassMethod make he _ (home static) key _ f).bind
      intro v hv
      apply (reachFrame_defineOwn away (home static) key _ ?_).bind
      · intro _ _
        rw [pure_bind]
        exact next _
      · exact ⟨by first | exact descriptorField_safe hv | exact descriptorNone_safe,
          by first | exact descriptorField_safe hv | exact descriptorNone_safe,
          by first | exact descriptorField_safe hv | exact descriptorNone_safe⟩
  case membersCons field =>
    simp only [resume]
    exact safe.keysFramed.bind fun _ _ => give_reachFrame (result := .keys _) trivial
  case fieldValue env a key init rest =>
    have he : Env.Safe A env := fun node h => roots node (by simp [CoreJS.Frame.nodes, h])
    have ha := roots (.obj a) (by simp [CoreJS.Frame.nodes])
    simp only [resume]
    apply safe.valFramed.bind
    intro v hv
    split
    · exact reachFrame_pure r R [] A _ ⟨⟨he, ha⟩, by simp⟩
    · exact (reachFrame_createData away ha key v hv).bind fun _ _ =>
        reachFrame_pure r R [] A _ ⟨⟨he, ha⟩, by simp⟩

end CoreJS.Machine

end

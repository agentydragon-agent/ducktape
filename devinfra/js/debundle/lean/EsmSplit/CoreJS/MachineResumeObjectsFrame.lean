module

public import EsmSplit.CoreJS.MachineResumeStep
public import EsmSplit.CoreJS.ObjectOpsFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} {n : Nat}

/-- [PropertyDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-propertydefinitionevaluation)
retains the target across evaluation of a key or value. A spread getter
may call back into the machine; the other frames only need their saved
roots, the delivered result and the fresh allocation region. -/
theorem resumeObjects_reachFrame (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (prev : InvocationFrames W G r R A n) :
    ResumeFramed W G r R A n .objects := by
  intro result f family safe roots
  have done : ReachFrame G r R [] A (Config.Safe A) (give .unit : M W Next) :=
    give_reachFrame trivial
  cases f <;> try contradiction
  all_goals simp only [resume, CoreJS.Frame.nodes, List.mem_append, List.mem_singleton] at roots ⊢
  case objectDone a =>
    apply safe.unitFramed.bind
    exact fun _ _ => give_reachFrame (safeVal_obj.2 (roots _ rfl))
  case arrayDone =>
    apply safe.valsFramed.bind
    intro vs hv
    apply (reachFrame_alloc _ (literalArray_nodes (intrinsic _) vs hv) objects).bind
    exact fun _ ha => give_reachFrame (safeVal_obj.2 ha)
  case propsRest env a ps =>
    apply safe.unitFramed.bind
    intro _ _
    exact reachFrame_pure r R [] A _
      ⟨⟨fun node h => roots node (.inl h), roots _ (.inr rfl)⟩, by simp⟩
  case propKey env a p =>
    have he : Env.Safe A env := fun node h => roots node (.inl h)
    have ha := roots (.obj a) (.inr rfl)
    have make := reachFrame_makeClassMethod (W := W) (cells := [])
      (fun e hs f name => reachFrame_makeFunc away cells (fun kind => by cases kind <;> exact intrinsic _)
        (fun f => by unfold Func.intrinsicProto; cases f.kind <;> exact intrinsic _)
        (fun o ho => reachFrame_alloc o ho objects) e hs f name) he a ha
    apply safe.valFramed.bind
    intro v _
    apply (reachFrame_toKey r R [] A v).bind
    intro key _
    cases p with
    | init =>
      exact reachFrame_pure r R [] A _ ⟨he, by simpa [CoreJS.Frame.nodes] using ha⟩
    | method _ f =>
      apply (make key "" f).bind
      exact fun value hv => (reachFrame_createData away ha key value hv).bind fun _ _ => done
    | getter _ f =>
      apply (make key "get " f).bind
      intro getter hg
      apply (reachFrame_defineOwn away ha key _
        ⟨descriptorNone_safe, descriptorField_safe hg, descriptorNone_safe⟩).bind
      exact fun _ _ => done
    | setter _ f =>
      apply (make key "set " f).bind
      intro setter hs
      apply (reachFrame_defineOwn away ha key _
        ⟨descriptorNone_safe, descriptorNone_safe, descriptorField_safe hs⟩).bind
      exact fun _ _ => done
    | spread | proto => exact reachFrame_unknown r R [] A _ _
  case propValue a key =>
    apply safe.valFramed.bind
    exact fun value hv => (reachFrame_createData away (roots _ rfl) key value hv).bind fun _ _ => done
  case propSpread a excluded =>
    apply safe.valFramed.bind
    intro source hs
    exact (reachFrame_copySpread away (call n) prev.calls (roots _ rfl) excluded source hs).bind fun _ _ => done
  case propProto a =>
    apply safe.valFramed.bind
    intro value hv
    cases value
    case obj parent =>
      exact (reachFrame_directProto away (roots _ rfl) (some parent)
        (fun _ h => by cases h; exact safeVal_obj.1 hv)).bind fun _ _ => done
    case null => exact (reachFrame_directProto away (roots _ rfl) none (fun _ h => by cases h)).bind fun _ _ => done
    case host => exact (reachFrame_unknown r R [] A (fun _ : Unit => True) _).bind fun _ _ => done
    all_goals exact done

end CoreJS.Machine

end

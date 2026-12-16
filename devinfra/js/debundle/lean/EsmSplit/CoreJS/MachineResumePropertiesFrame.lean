module

public import EsmSplit.CoreJS.MachineResumeStep
import EsmSplit.CoreJS.ExpressionOpsFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} {n : Nat}

/-- The modeled [ChainEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-chainevaluation)
keeps the base as the receiver after a property read. A super chain starts
with the environment's receiver; a call clears the receiver. -/
theorem resumeProperties_reachFrame (away : Away r R A)
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (prev : InvocationFrames W G r R A n) :
    ResumeFramed W G r R A n .properties := by
  have get := reachFrame_getProp away (call n) prev.calls (intrinsic _) (intrinsic _) intrinsic
  have undef : SafeVal A .undef := by simp [SafeVal, Val.nodes]
  intro result f family safe roots
  cases f <;> simp only [resumeFamily, reduceCtorEq] at family
  all_goals simp only [resume, hooks]
  case getBase | hasKey | deleteBase =>
    apply safe.valFramed.bind
    intro v hv
    exact reachFrame_pure r R [] A _ ⟨roots, by simpa [CoreJS.Frame.nodes, SafeVal] using hv⟩
  case getKey base =>
    apply safe.valFramed.bind
    intro key _
    exact (get base key roots).bind fun _ hv => give_reachFrame hv
  case superGetKey env =>
    apply safe.valFramed.bind
    intro key _
    exact (reachFrame_getSuperProp away (call n) prev.calls env roots key).bind
      fun _ hv => give_reachFrame hv
  case chainBase env steps superReceiver =>
    apply safe.valFramed.bind
    intro value hv
    have he : Env.Safe A env := roots
    apply reachFrame_pure
    exact ⟨⟨he, hv, by split; exact he.this; exact undef⟩, by simp⟩
  case chainGet env tail value =>
    have he : Env.Safe A env := fun node h => roots node (List.mem_append_left _ h)
    have hv : SafeVal A value := fun node h => roots node (List.mem_append_right _ h)
    apply safe.valFramed.bind
    intro key _
    exact (get value key hv).bind fun _ hp =>
      reachFrame_pure r R [] A _ ⟨⟨he, hp, hv⟩, by simp⟩
  case chainCall env tail value receiver =>
    have he : Env.Safe A env := fun node h =>
      roots node (List.mem_append_left _ (List.mem_append_left _ h))
    have hv : SafeVal A value := fun node h =>
      roots node (List.mem_append_left _ (List.mem_append_right _ h))
    have hr : SafeVal A receiver := fun node h => roots node (List.mem_append_right _ h)
    apply safe.valsFramed.bind
    intro args ha
    exact (prev.calls value receiver args hv hr ha).bind fun _ hv' =>
      reachFrame_pure r R [] A _ ⟨⟨he, hv', undef⟩, by simp⟩
  case hasBase key =>
    apply safe.valFramed.bind
    intro base hb
    exact (reachFrame_hasProp away (intrinsic _) key base hb).bind fun _ hv => give_reachFrame hv
  case deleteKey base =>
    apply safe.valFramed.bind
    intro key _
    exact (reachFrame_deleteProp away base key roots).bind fun _ hv => give_reachFrame hv

end CoreJS.Machine

end

module

public import EsmSplit.CoreJS.MachineResumeStep

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} {n : Nat}

private theorem cursorSafe {cursor : IteratorCursor} (kept : ∀ node ∈ cursor.nodes, A node) :
    cursor.Safe A := by
  cases cursor with
  | array => exact kept _ (by simp [IteratorCursor.nodes])
  | object => exact ⟨kept _ List.mem_cons_self, fun node mem => kept node (List.mem_cons_of_mem _ mem)⟩

/-- [KeyedBindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-keyedbindinginitialization)
reads the property through the machine's call hook, so a getter may reenter
or throw. The rest of the pattern retains the original source. On normal
[IteratorBindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-iteratorbindinginitialization)
resumption, the guard passes on the saved cursor. Closing an iterator on a
throw belongs to unwinding. -/
theorem resumeBinding_reachFrame (away : Away r R A) (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (prev : InvocationFrames W G r R A n) : ResumeFramed W G r R A n .binding := by
  intro result f family safe roots
  cases f <;> simp only [resumeFamily, reduceCtorEq] at family
  all_goals
    rw [CoreJS.Frame.nodes] at roots
    rw [resume]
  case bindPropKey env kind field rest value =>
    have source : SafeVal A value := fun node mem => roots node (List.mem_append_right _ mem)
    apply safe.valFramed.bind
    intro key _
    apply (reachFrame_getProp away (call n) prev.calls (intrinsic _) (intrinsic _) intrinsic value key source).bind
    intro v hv
    apply reachFrame_pure
    refine ⟨⟨fun node mem => roots node (List.mem_append_left _ mem), hv⟩, ?_⟩
    simpa only [List.flatMap_cons, List.flatMap_nil, CoreJS.Frame.nodes, List.append_nil] using roots
  case bindPropsRest =>
    apply safe.unitFramed.bind
    intro _ _
    exact reachFrame_pure r R [] A _ ⟨⟨fun node mem => roots node (List.mem_append_left _ mem),
      fun node mem => roots node (List.mem_append_right _ mem)⟩, by simp⟩
  case bindElemGuard =>
    apply safe.unitFramed.bind
    intro _ _
    apply reachFrame_pure
    refine ⟨⟨fun node mem => roots node (List.mem_append_left _ mem), ?_⟩, by simp⟩
    intro cursor member
    apply cursorSafe
    intro node mem
    exact roots node (List.mem_append_right _ (List.mem_flatMap.mpr ⟨cursor, Option.mem_toList.mpr member, mem⟩))
  case bindDefault =>
    apply safe.valFramed.bind
    intro v hv
    exact reachFrame_pure r R [] A _ ⟨⟨roots, hv⟩, by simp⟩

end CoreJS.Machine

end

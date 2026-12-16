module

public import EsmSplit.CoreJS.MachineRunFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}

/-- [ThrowCompletion](https://tc39.es/ecma262/#sec-throwcompletion)
becomes machine control over the frames below the current action. -/
theorem guarded_reachFrame {m : M W Next}
    (h : ReachFrame G r R [] A (Config.Safe A) m) :
    ReachFrame G r R [] A (Config.Safe A) (guarded m) := by
  apply h.attempt.bind
  intro result safe
  cases result with
  | ok next => exact reachFrame_pure r R [] A next safe
  | error v => exact reachFrame_pure r R [] A (P := Config.Safe A) (.raise v, []) ⟨safe, by simp⟩

theorem Next.over_safe {k : List Frame} {next : Next}
    (tail : ∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node)
    (safe : Config.Safe A next) : Config.Safe A (Next.over k next) := by
  refine ⟨safe.1, ?_⟩
  simp only [Next.over, List.flatMap_append, List.mem_append]
  exact fun node mem => mem.elim (safe.2 node) (tail node)

private theorem cursor_safe {cursor : IteratorCursor}
    (safe : ∀ node ∈ cursor.nodes, A node) : cursor.Safe A := by
  cases cursor with
  | array => exact safe _ (by simp [IteratorCursor.nodes])
  | object => exact ⟨safe _ (by simp [IteratorCursor.nodes]),
      fun node mem => safe node (List.mem_cons_of_mem _ mem)⟩

/-- [CatchClauseEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-catchclauseevaluation)
may introduce a binding for the thrown value. A finally frame retains it.
[IteratorClose](https://tc39.es/ecma262/#sec-iteratorclose) may call user
code for a destructuring or for-of iterator before propagation. -/
theorem unwind_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    {h : Hooks W} (calls : CallFramed G r R [] A h.call)
    (v : Val) (f : Frame) (hv : SafeVal A v) (hf : ∀ node ∈ CoreJS.Frame.nodes f, A node) :
    ReachFrame G r R [] A (Config.Safe A) (unwind h v f) := by
  have propagate : ReachFrame G r R [] A (Config.Safe A) (pure (.raise v, []) : M W Next) :=
    reachFrame_pure r R [] A _ ⟨hv, by simp⟩
  unfold unwind
  split
  · rename_i env param handler
    cases param with
    | none => exact reachFrame_pure r R [] A _ ⟨hf, by simp⟩
    | some x =>
      apply (reachFrame_declare away outside env [(x, {value := some v, mutable := true})] hf ?_).bind
      · exact fun _ safe => reachFrame_pure r R [] A _ ⟨safe, by simp⟩
      · intro p mem
        obtain rfl := List.mem_singleton.mp mem
        simpa only [SafeVal, Binding.nodes, Option.toList_some, List.flatMap_cons, List.flatMap_nil,
          List.append_nil] using hv
  · apply reachFrame_pure
    refine ⟨hf, ?_⟩
    simpa only [SafeVal, List.flatMap_cons, List.flatMap_nil, CoreJS.Frame.nodes, List.append_nil] using hv
  · exact ReachFrame.of_frames (frames_throwVal r R _) fun _ hs _ => ⟨hv, hs⟩
  · rename_i env kind elems cursor rest
    simp only [CoreJS.Frame.nodes, Option.toList_some, List.flatMap_cons, List.flatMap_nil,
      List.append_nil, List.mem_append] at hf
    apply (iteratorClose_reachFrame (P := fun next : Option IteratorCursor => ∀ c ∈ next, c.Safe A)
      away h.call calls (intrinsic _) (intrinsic _) intrinsic (intrinsic _) cursor
      (cursor_safe fun n mem => hf n (.inr mem)) (.error v) hv).bind
    exact fun _ safe => reachFrame_pure r R [] A _ ⟨⟨fun n mem => hf n (.inl mem), safe⟩, by simp⟩
  · rename_i env kind pattern body cursor
    apply (iteratorClose_reachFrame (P := fun flow : Flow => ∀ x, flow = .ret x → SafeVal A x)
      away h.call calls (intrinsic _) (intrinsic _) intrinsic (intrinsic _) cursor
      (cursor_safe fun n mem => hf n (List.mem_append_right _ mem)) (.error v) hv).bind
    exact fun _ safe => reachFrame_pure r R [] A _ ⟨safe, by simp⟩
  · exact propagate

private theorem over {k : List Frame} {m : M W Next}
    (tail : ∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node)
    (h : ReachFrame G r R [] A (Config.Safe A) m) :
    ReachFrame G r R [] A (Config.Safe A) (Next.over k <$> guarded m) := by
  rw [map_eq_pure_bind]
  exact (guarded_reachFrame h).bind fun next safe =>
    reachFrame_pure r R [] A _ (Next.over_safe tail safe)

/-- One machine tick either enters a control, delivers a result to the
top frame, or unwinds a throw through it. The lower fuel bounds cover
reentry from runtime operations and nested expression evaluation. -/
theorem advance_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (enterSafe : ∀ n, InvocationFrames W G r R A n → RunFrame W G r R A n →
      ∀ c, Control.Safe A c → ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) c))
    (resumeSafe : ∀ n, InvocationFrames W G r R A n → RunFrame W G r R A n →
      ∀ result f, Ret.Safe A result → (∀ node ∈ CoreJS.Frame.nodes f, A node) →
        ReachFrame G r R [] A (Config.Safe A) (resume (hooks W n) result f)) :
    AdvanceFrame W G r R A := by
  intro n prev lower c safe _
  obtain ⟨hc, hk⟩ := safe
  unfold step
  split
  · simp only [List.flatMap_cons, List.mem_append] at hk
    exact over (fun node mem => hk node (.inr mem))
      (resumeSafe n prev lower _ _ hc fun node mem => hk node (.inl mem))
  · simp only [List.flatMap_cons, List.mem_append] at hk
    exact over (fun node mem => hk node (.inr mem))
      (unwind_reachFrame away outside intrinsic (h := hooks W n) prev.calls _ _ hc
        fun node mem => hk node (.inl mem))
  · exact over hk (enterSafe n prev lower _ hc)

end CoreJS.Machine

end

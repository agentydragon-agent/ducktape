module

public import EsmSplit.CoreJS.MachineResumeStep

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}

private abbrev SafeFlow (A : HeapNode → Prop) (f : Flow) := ∀ v, f = .ret v → SafeVal A v

private theorem deliver {flow : Flow} (safe : SafeFlow A flow) :
    ReachFrame G r R [] A (Config.Safe A) (give (.flow flow) : M W Next) :=
  give_reachFrame safe

private theorem raised {v : Val} (safe : SafeVal A v) :
    ReachFrame G r R [] A (Config.Safe A) (throwVal v : M W Next) :=
  ReachFrame.of_frames (frames_throwVal r R v) fun _ hs _ => ⟨safe, hs⟩

/-- [CreatePerIterationEnvironment](https://tc39.es/ecma262/#sec-createperiterationenvironment)
copies the loop bindings before evaluating the update. The update frame
retains that new environment, not just the environment of the body. -/
private theorem advance (away : Away r R A)
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (env : Env) (fresh : List Name) (test update : Expr) (body : Stmt) (post : Bool)
    (safe : Env.Safe A env) :
    ReachFrame G r R [] A (Config.Safe A)
      (loopAdvance env fresh test update body post : M W Next) := by
  apply (reachFrame_copyBindings away cells env fresh safe).bind
  intro next hn
  apply reachFrame_pure
  refine ⟨hn, ?_⟩
  simpa only [List.flatMap_cons, List.flatMap_nil, CoreJS.Frame.nodes, List.append_nil] using hn

/-- [IteratorClose](https://tc39.es/ecma262/#sec-iteratorclose) may call
user code even on a break. Preserve the completion through that call. -/
private theorem close (away : Away r R A) (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    {call : Call W} (calls : CallFramed G r R [] A call)
    {cursor : IteratorCursor} (hc : cursor.Safe A) {flow : Flow} (safe : SafeFlow A flow) :
    ReachFrame G r R [] A (Config.Safe A)
      (do give (.flow (← iteratorClose call cursor (.ok flow))) : M W Next) :=
  (iteratorClose_reachFrame (P := SafeFlow A) away call calls (intrinsic _) (intrinsic _)
    intrinsic (intrinsic _) cursor hc (.ok flow) safe).bind fun _ kept => deliver kept

/-- Resume only statement continuations. The incoming result is
projected at its actual kind, so a mismatched result remains a stop. -/
theorem resumeStatements_reachFrame (away : Away r R A)
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) {n : Nat}
    (prev : InvocationFrames W G r R A n) : ResumeFramed W G r R A n .statements := by
  have normal : ReachFrame G r R [] A (Config.Safe A) (give (.flow .normal) : M W Next) :=
    deliver (fun _ eq => by cases eq)
  intro result f family safe roots
  cases f <;> simp only [resumeFamily, reduceCtorEq] at family
  all_goals simp only [resume]
  case exprStmt => exact safe.valFramed.bind fun _ _ => normal
  case declStmt env kind x =>
    apply safe.valFramed.bind
    intro v hv
    split
    · exact (reachFrame_writeVar away env x v roots hv).bind fun _ _ => normal
    · exact (reachFrame_initVar away env x v roots hv).bind fun _ _ => normal
  case bindStmt =>
    apply safe.valFramed.bind
    exact fun _ hv => reachFrame_pure r R [] A _ ⟨⟨roots, hv⟩, by simp [CoreJS.Frame.nodes]⟩
  case unitNormal => exact safe.unitFramed.bind fun _ _ => normal
  case retStmt =>
    apply safe.valFramed.bind
    exact fun _ hv => deliver (fun _ eq => by cases eq; exact hv)
  case iteTest =>
    apply safe.valFramed.bind
    intro v _
    apply (reachFrame_lift (P := fun _ => True) _ (fun _ _ => trivial)).bind
    intro test _
    split <;> exact reachFrame_pure r R [] A _ ⟨roots, by simp⟩
  case loopInit env _ _ _ _ _ =>
    apply safe.flowFramed.bind
    intro _ _
    apply (reachFrame_copyBindings away cells env _ roots).bind
    exact fun _ hn => reachFrame_pure r R [] A _ ⟨hn, by simp⟩
  case loopTest =>
    apply safe.valFramed.bind
    intro v _
    apply (reachFrame_lift (P := fun _ => True) _ (fun _ _ => trivial)).bind
    intro test _
    split
    · apply reachFrame_pure
      refine ⟨roots, ?_⟩
      simpa only [List.flatMap_cons, List.flatMap_nil, CoreJS.Frame.nodes, List.append_nil] using roots
    · exact normal
  case loopBody env fresh test update body post =>
    apply safe.flowFramed.bind
    intro flow hf
    split
    · exact normal
    · exact deliver hf
    · exact deliver hf
    · exact deliver hf
    · split
      · apply reachFrame_pure
        refine ⟨roots, ?_⟩
        simpa only [List.flatMap_cons, List.flatMap_nil, CoreJS.Frame.nodes, List.append_nil] using roots
      · exact advance away cells env fresh test update body post roots
  case loopPostTest env fresh test update body post =>
    apply safe.valFramed.bind
    intro v _
    apply (reachFrame_lift (P := fun _ => True) _ (fun _ _ => trivial)).bind
    intro testResult _
    split
    · exact advance away cells env fresh test update body post roots
    · exact normal
  case loopUpdate =>
    apply safe.valFramed.bind
    exact fun _ _ => reachFrame_pure r R [] A _ ⟨roots, by simp⟩
  case breakScope =>
    apply safe.flowFramed.bind
    intro flow hf
    split
    · exact normal
    · exact deliver hf
  case forOfSource =>
    apply safe.valFramed.bind
    intro v hv
    apply (getIterator_reachFrame away (call n) prev.calls (intrinsic _) (intrinsic _)
      intrinsic (intrinsic _) v hv).bind
    exact fun _ hc => reachFrame_pure r R [] A _ ⟨⟨roots, hc⟩, by simp⟩
  case forOfBound =>
    apply safe.unitFramed.bind
    exact fun _ _ => reachFrame_pure r R [] A _ ⟨roots, by simp⟩
  case forOfTurn env kind pattern body cursor =>
    have he : Env.Safe A env := fun n mem => roots n (List.mem_append_left _ mem)
    have hc : cursor.Safe A := by
      have h : ∀ node ∈ cursor.nodes, A node := fun n mem => roots n (List.mem_append_right _ mem)
      cases cursor with
      | array => exact h _ (by simp [IteratorCursor.nodes])
      | object => exact ⟨h _ (by simp [IteratorCursor.nodes]), fun n mem => h n (List.mem_cons_of_mem _ mem)⟩
    apply safe.flowFramed.bind
    intro flow hf
    cases flow
    case normal | cont => exact reachFrame_pure r R [] A _ ⟨⟨he, hc⟩, by simp⟩
    case brk => exact close away intrinsic prev.calls hc (fun _ eq => by cases eq)
    all_goals exact close away intrinsic prev.calls hc hf
  case labelScope | labelContinue =>
    apply safe.flowFramed.bind
    intro flow hf
    split
    · split <;> exact deliver (fun _ eq => by cases eq)
    · exact deliver hf
  case throwStmt => exact safe.valFramed.bind fun _ hv => raised hv
  case «catch» => exact safe.flowFramed.bind fun _ hf => deliver hf
  case «finally» =>
    apply safe.flowFramed.bind
    intro flow hf
    apply reachFrame_pure
    refine ⟨roots, ?_⟩
    simp only [List.flatMap_cons, List.flatMap_nil, CoreJS.Frame.nodes, List.append_nil]
    cases flow
    case ret v => exact hf v rfl
    all_goals simp [Flow.nodes]
  case afterFinally body =>
    apply safe.flowFramed.bind
    intro flow hf
    split
    · -- A normal finalizer restores the saved completion; a jump overrides it.
      cases body with
      | error reason => exact raised roots
      | ok saved =>
        apply deliver
        intro v eq
        subst saved
        exact roots
    · exact deliver hf
  case stmtsRest =>
    apply safe.flowFramed.bind
    intro flow hf
    split
    · exact reachFrame_pure r R [] A _ ⟨roots, by simp⟩
    · exact deliver hf

end CoreJS.Machine

end

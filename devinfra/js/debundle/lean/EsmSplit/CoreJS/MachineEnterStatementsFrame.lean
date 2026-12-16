module

public import EsmSplit.CoreJS.InitClosuresFrame
public import EsmSplit.CoreJS.MachineRunFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}
  {n : Nat} {env : Env}

private theorem blockFrame (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (safe : Env.Safe A env) (ss : List Stmt) :
    ReachFrame G r R [] A (Env.Safe A) (enterBlock env ss : M W Env) := by
  apply reachFrame_enterBlock away cells _ _ (fun o ho => reachFrame_alloc o ho objects) env safe ss
  · intro kind
    cases kind <;> exact intrinsic _
  · intro f
    unfold Func.intrinsicProto
    cases f.kind <;> exact intrinsic _

private theorem normalFrame :
    ReachFrame G r R [] A (Config.Safe A) (give (.flow .normal) : M W Next) :=
  reachFrame_pure r R [] A _ ⟨(by intro v h; cases h), by simp⟩

theorem enter_stmts_reachFrame {ss : List Stmt} (safe : Control.Safe A (.stmts env ss)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.stmts env ss)) := by
  cases ss with
  | nil => exact normalFrame
  | cons s ss =>
    simp only [enter]
    exact reachFrame_pure r R [] A _ ⟨safe, by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using safe⟩

theorem enter_loop_reachFrame {fresh : List Name} {test update : Expr} {body : Stmt} {postTest : Bool}
    (safe : Control.Safe A (.loop env fresh test update body postTest)) :
    ReachFrame G r R [] A (Config.Safe A)
      (enter (hooks W n) (.loop env fresh test update body postTest)) := by
  simp only [enter]
  split <;> exact reachFrame_pure r R [] A _ ⟨safe, by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using safe⟩

theorem enter_ret_reachFrame {result : Ret} (safe : Control.Safe A (.ret result)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.ret result)) := by
  simp only [enter, give]
  exact reachFrame_pure r R [] A _ ⟨safe, by simp⟩

theorem enter_raise_reachFrame {v : Val} (safe : Control.Safe A (.raise v)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.raise v)) := by
  simp only [enter]
  exact reachFrame_pure r R [] A _ ⟨safe, by simp⟩

variable {kind : DeclKind} {pattern : BindingPattern} {body : Stmt}

/-- The successful step of a for-of loop retains the iterator in the
continuation and passes the value to the current iteration. -/
theorem enter_forOfNext_reachFrame {cursor : IteratorCursor} (away : Away r R A)
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (prev : InvocationFrames W G r R A n)
    (safe : Control.Safe A (.forOfNext env kind pattern body cursor)) :
    ReachFrame G r R [] A (Config.Safe A)
      (enter (hooks W n) (.forOfNext env kind pattern body cursor)) := by
  obtain ⟨he, hc⟩ := safe
  simp only [enter]
  apply (iteratorStep_reachFrame away (call n) prev.calls (intrinsic _) (intrinsic _) intrinsic
    cursor true hc).bind
  rintro (_ | ⟨v, next⟩) step
  · exact normalFrame
  obtain ⟨hv, hn⟩ := step
  apply reachFrame_pure
  refine ⟨⟨he, hv⟩, ?_⟩
  simp only [List.flatMap_cons, List.flatMap_nil, List.append_nil, CoreJS.Frame.nodes, List.mem_append]
  intro node mem
  rcases mem with h | h
  · exact he node h
  cases next with
  | array a i =>
    simp [IteratorCursor.nodes] at h
    exact h.symm ▸ hn
  | object a f =>
    simp only [IteratorCursor.nodes, List.mem_cons] at h
    exact h.elim (fun eq => eq.symm ▸ hn.1) (hn.2 node)

theorem enter_forOfTurn_reachFrame {value : Val} (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (safe : Control.Safe A (.forOfTurn env kind pattern body value)) :
    ReachFrame G r R [] A (Config.Safe A)
      (enter (hooks W n) (.forOfTurn env kind pattern body value)) := by
  simp only [enter]
  apply (blockFrame away objects cells intrinsic safe.1 _).bind
  intro iteration hi
  exact reachFrame_pure r R [] A _ ⟨⟨hi, safe.2⟩, by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using hi⟩

theorem enter_stmt_reachFrame {s : Stmt} (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (prev : InvocationFrames W G r R A n)
    (safe : Control.Safe A (.stmt env s)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.stmt env s)) := by
  change Env.Safe A env at safe
  have block := blockFrame (W := W) away objects cells intrinsic safe
  cases s
  case «opaque» code decls funs free action =>
    have roots := opaqueCells_nodes safe decls funs free
    cases action with
    | world =>
      simp only [enter, hooks]
      apply (reachFrame_toW r R [] A env.this safe.this).bind
      intro this _
      exact ((prev.conversation code _ (.run code 0 (.prim .undef) this [] false) roots).withCells roots).bind
        fun _ _ => normalFrame
    | closures fns =>
      simp only [enter]
      exact (reachFrame_initClosures away objects (intrinsic _) (intrinsic _) code _ roots env safe
        decls fns (funs.length + 1)).bind fun _ _ => normalFrame
  case block =>
    simp only [enter]
    apply (block _).bind
    intro e he
    exact reachFrame_pure r R [] A _ ⟨he, by simp⟩
  case loop =>
    simp only [enter]
    apply (block _).bind
    intro e he
    exact reachFrame_pure r R [] A _ ⟨he, by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using he⟩
  case forOf =>
    simp only [enter]
    apply (block _).bind
    intro e he
    exact reachFrame_pure r R [] A _ ⟨he, by simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using safe⟩
  all_goals
    simp only [enter, give]
    apply reachFrame_pure
    constructor
    · first | exact safe | intro v h; cases h
    · first | simp [CoreJS.Frame.nodes] <;> done | simpa [CoreJS.Frame.nodes, Control.Safe, Env.Safe] using safe

end CoreJS.Machine

end

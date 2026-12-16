module

public import EsmSplit.CoreJS.BindingFrame
public import EsmSplit.CoreJS.HeapGraph
public import EsmSplit.CoreJS.IteratorFrame
public import EsmSplit.CoreJS.MachineRunFrame
public import EsmSplit.CoreJS.Request.Allocation

public section

/-! Reachability frames for the machine's binding-pattern entry controls. -/

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {A : HeapNode → Prop} {n : Nat}

private theorem iteratorCursorSafe_nodes {cursor : IteratorCursor} (safe : IteratorCursor.Safe A cursor) :
    ∀ node ∈ IteratorCursor.nodes cursor, A node := by
  cases cursor with
  | array source index =>
    intro node member
    simp only [IteratorCursor.nodes, List.mem_singleton] at member
    cases member
    exact safe
  | object receiver next =>
    obtain ⟨receiverSafe, nextSafe⟩ := safe
    intro node member
    simp only [IteratorCursor.nodes, List.mem_cons] at member
    rcases member with rfl | member
    · exact receiverSafe
    · exact nextSafe node member

theorem enter_bind_reachFrame (away : Away r R A)
    (objectRoot : A (.obj objectProto)) (arrayRoot : A (.obj arrayProto))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (arrayIteratorRoot : A (.obj arrayIteratorProto))
    (prev : InvocationFrames W G r R A n)
    (env : Env) (kind : DeclKind) (pattern : BindingPattern) (value : Val)
    (safe : Control.Safe A (.bind env kind pattern value)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.bind env kind pattern value)) := by
  obtain ⟨henv, hvalue⟩ := safe
  cases pattern with
  | name name =>
    have unitResult :
        ReachFrame G r R [] A (Config.Safe A)
          (pure (Control.ret Ret.unit, []) : M W Next) :=
      reachFrame_pure r R [] A (Control.ret Ret.unit, [])
        (by simp [Config.Safe, Control.Safe, Ret.Safe])
    cases kind with
    | var =>
      simp only [enter, beq_self_eq_true, ↓reduceIte, give]
      exact (reachFrame_writeVar away env name value henv hvalue).bind fun _ _ => unitResult
    | let_ =>
      have notVar : (DeclKind.let_ == DeclKind.var) = false := rfl
      simp only [enter, notVar, give]
      exact (reachFrame_initVar away env name value henv hvalue).bind fun _ _ => unitResult
    | const =>
      have notVar : (DeclKind.const == DeclKind.var) = false := rfl
      simp only [enter, notVar, give]
      exact (reachFrame_initVar away env name value henv hvalue).bind fun _ _ => unitResult
  | object props =>
    have propsSafe (v : Val) (hv : SafeVal A v) :
        ReachFrame G r R [] A (Config.Safe A)
          (pure (Control.bindProps env kind props v, []) : M W Next) :=
      reachFrame_pure r R [] A (Control.bindProps env kind props v, [])
        (by simp [Config.Safe, Control.Safe, henv, hv])
    cases value with
    | undef =>
      simp only [enter]
      exact reachFrame_typeError "cannot destructure undefined or null"
    | null =>
      simp only [enter]
      exact reachFrame_typeError "cannot destructure undefined or null"
    | obj _ | bool _ | bigint _ | num _ | str _ | symbol _ | error _ _ | host _ =>
      simp only [enter]
      exact propsSafe _ hvalue
  | array elements rest =>
    simp only [enter]
    refine
      (getIterator_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic
          arrayIteratorRoot value hvalue).bind fun cursor hcursor => ?_
    exact reachFrame_pure r R [] A
      (Control.bindElems env kind elements (some cursor) rest, [])
      (by simp [Config.Safe, Control.Safe, henv, hcursor])
  | defaultValue target init =>
    have bindSafe (v : Val) (hv : SafeVal A v) :
        ReachFrame G r R [] A (Config.Safe A)
          (pure (Control.bind env kind target v, []) : M W Next) :=
      reachFrame_pure r R [] A (Control.bind env kind target v, [])
        (by simp [Config.Safe, Control.Safe, henv, hv])
    cases value with
    | undef =>
      simp only [enter]
      refine reachFrame_pure r R [] A
        (Control.expr env init, [Frame.bindDefault env kind target]) ?_
      constructor
      · exact henv
      · intro node member
        have member' : node ∈ env.nodes := by simpa [Frame.nodes] using member
        exact henv node member'
    | null | bool _ | bigint _ | num _ | str _ | symbol _ | obj _ | error _ _ | host _ =>
      simp only [enter]
      exact bindSafe _ hvalue

theorem enter_bindProps_reachFrame (env : Env) (kind : DeclKind)
    (props : List (Expr × BindingPattern)) (value : Val)
    (safe : Control.Safe A (.bindProps env kind props value)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.bindProps env kind props value)) := by
  obtain ⟨henv, hvalue⟩ := safe
  cases props with
  | nil =>
    simp only [enter, give]
    exact reachFrame_pure r R [] A (Control.ret Ret.unit, [])
      (by simp [Config.Safe, Control.Safe, Ret.Safe])
  | cons head rest =>
    obtain ⟨key, field⟩ := head
    simp only [enter]
    refine reachFrame_pure r R [] A
      (Control.expr env key, [Frame.bindPropKey env kind field rest value]) ?_
    constructor
    · exact henv
    · intro node member
      have member' : node ∈ env.nodes ++ value.nodes := by simpa [Frame.nodes] using member
      rcases List.mem_append.mp member' with envNode | valueNode
      · exact henv node envNode
      · exact hvalue node valueNode

theorem enter_bindElems_reachFrame (away : Away r R A)
    (objectRoot : A (.obj objectProto)) (arrayRoot : A (.obj arrayProto))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (prev : InvocationFrames W G r R A n)
    (env : Env) (kind : DeclKind) (elements : List (Option BindingPattern))
    (cursor : Option IteratorCursor) (rest : Option BindingPattern)
    (safe : Control.Safe A (.bindElems env kind elements cursor rest)) :
    ReachFrame G r R [] A (Config.Safe A)
      (enter (hooks W n) (.bindElems env kind elements cursor rest)) := by
  obtain ⟨henv, hcursor⟩ := safe
  cases elements with
  | nil =>
    simp only [enter]
    refine reachFrame_pure r R [] A (Control.bindRest env kind cursor rest, []) ?_
    exact ⟨⟨henv, hcursor⟩, by simp⟩
  | cons pattern elements =>
    cases cursor with
    | none =>
      simp only [enter, Option.elim_none, pure_bind, Option.map_none, Option.getD_none]
      cases pattern with
      | none =>
        have safeControl : Control.Safe A (Control.bindElems env kind elements none rest) := by
          change Env.Safe A env ∧ (∀ c ∈ (none : Option IteratorCursor), IteratorCursor.Safe A c)
          exact ⟨henv, by intro c hc; cases hc⟩
        have safeConfig : Config.Safe A (Control.bindElems env kind elements none rest, []) := by
          change Control.Safe A (Control.bindElems env kind elements none rest) ∧ _
          exact ⟨safeControl, by simp⟩
        exact reachFrame_pure r R [] A (Control.bindElems env kind elements none rest, []) safeConfig
      | some pattern =>
        refine reachFrame_pure r R [] A
          (Control.bind env kind pattern .undef, [Frame.bindElemGuard env kind elements none rest]) ?_
        constructor
        · exact ⟨henv, by simp [SafeVal, Val.nodes]⟩
        · intro node member
          have member' : node ∈ env.nodes := by simpa [Frame.nodes] using member
          exact henv node member'
    | some cursor =>
      have cursorSafe : IteratorCursor.Safe A cursor := hcursor cursor (by simp)
      refine
        (iteratorStep_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic
            cursor pattern.isSome cursorSafe).bind fun result hresult => ?_
      cases result with
      | none =>
        simp only [Option.map_none, Option.getD_none]
        cases pattern with
        | none =>
          have safeControl : Control.Safe A (Control.bindElems env kind elements none rest) := by
            change Env.Safe A env ∧ (∀ c ∈ (none : Option IteratorCursor), IteratorCursor.Safe A c)
            exact ⟨henv, by intro c hc; cases hc⟩
          have safeConfig : Config.Safe A (Control.bindElems env kind elements none rest, []) := by
            change Control.Safe A (Control.bindElems env kind elements none rest) ∧ _
            exact ⟨safeControl, by simp⟩
          exact reachFrame_pure r R [] A (Control.bindElems env kind elements none rest, []) safeConfig
        | some pattern =>
          refine reachFrame_pure r R [] A
            (Control.bind env kind pattern .undef, [Frame.bindElemGuard env kind elements none rest]) ?_
          constructor
          · exact ⟨henv, by simp [SafeVal, Val.nodes]⟩
          · intro node member
            have member' : node ∈ env.nodes := by simpa [Frame.nodes] using member
            exact henv node member'
      | some pair =>
        obtain ⟨value, next⟩ := pair
        have hvalue : SafeVal A value := hresult.1
        have hnext : IteratorCursor.Safe A next := hresult.2
        cases pattern with
        | none =>
          simp only [Option.map_some]
          exact reachFrame_pure r R [] A (Control.bindElems env kind elements (some next) rest, [])
            (by simp [Config.Safe, Control.Safe, henv, hnext])
        | some pattern =>
          simp only [Option.map_some, Option.getD_some]
          refine reachFrame_pure r R [] A
            (Control.bind env kind pattern value,
              [Frame.bindElemGuard env kind elements (some next) rest]) ?_
          constructor
          · exact ⟨henv, hvalue⟩
          · intro node member
            have member' : node ∈ env.nodes ++ IteratorCursor.nodes next := by
              simpa [Frame.nodes] using member
            rcases List.mem_append.mp member' with envNode | cursorNode
            · exact henv node envNode
            · exact iteratorCursorSafe_nodes hnext node cursorNode

theorem enter_bindRest_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (objectRoot : A (.obj objectProto)) (arrayRoot : A (.obj arrayProto))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (arrayIteratorRoot : A (.obj arrayIteratorProto))
    (prev : InvocationFrames W G r R A n)
    (env : Env) (kind : DeclKind) (cursor : Option IteratorCursor)
    (rest : Option BindingPattern)
    (safe : Control.Safe A (.bindRest env kind cursor rest)) :
    ReachFrame G r R [] A (Config.Safe A)
      (enter (hooks W n) (.bindRest env kind cursor rest)) := by
  obtain ⟨henv, hcursor⟩ := safe
  cases cursor with
  | none =>
    cases rest with
    | none =>
      simp only [enter, give]
      exact reachFrame_pure r R [] A (Control.ret Ret.unit, [])
        (by simp [Config.Safe, Control.Safe, Ret.Safe])
    | some pattern =>
      simp only [enter]
      refine (reachFrame_alloc (arrayObject []) (literalArray_nodes arrayRoot [] (by simp)) outside).bind
        fun array harray => ?_
      exact reachFrame_pure r R [] A (Control.bind env kind pattern (.obj array), [])
        (by simp [Config.Safe, Control.Safe, henv, safeVal_obj.2 harray])
  | some cursor =>
    have cursorSafe : IteratorCursor.Safe A cursor := hcursor cursor (by simp)
    cases rest with
    | none =>
      simp only [enter, give]
      exact
        (iteratorClose_reachFrame (P := fun _ : Unit => True) away (hooks W n).call prev.calls
          objectRoot arrayRoot intrinsic arrayIteratorRoot cursor cursorSafe (.ok ()) trivial).bind fun _ _ =>
            reachFrame_pure r R [] A (Control.ret Ret.unit, [])
              (by simp [Config.Safe, Control.Safe, Ret.Safe])
    | some pattern =>
      simp only [enter, hooks]
      refine
        (collectIterator_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic n
          cursor cursorSafe).bind fun values hvalues => ?_
      refine
        (reachFrame_alloc (arrayObject values) (literalArray_nodes arrayRoot values hvalues) outside).bind
          fun array harray => ?_
      exact reachFrame_pure r R [] A (Control.bind env kind pattern (.obj array), [])
        (by simp [Config.Safe, Control.Safe, henv, safeVal_obj.2 harray])

end CoreJS.Machine

end

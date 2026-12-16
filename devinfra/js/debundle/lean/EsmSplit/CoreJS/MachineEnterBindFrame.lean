module

public import EsmSplit.CoreJS.BindingFrame
public import EsmSplit.CoreJS.IteratorFrame
public import EsmSplit.CoreJS.MachineRunFrame
public import EsmSplit.CoreJS.Request.Allocation

public section

/-! Reachability frames for the machine's binding-pattern entry controls. -/

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {A : HeapNode → Prop} {n : Nat}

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
          (pure (.ret .unit, []) : M W Next) :=
      reachFrame_pure r R [] A (.ret .unit, []) (by simp [Config.Safe, Control.Safe, Ret.Safe])
    cases kind with
    | var =>
      simp only [enter, beq_self_eq_true, ↓reduceIte, give]
      exact (reachFrame_writeVar away env name value henv hvalue).bind fun _ _ => unitResult
    | let_ =>
      simp only [enter, beq_false_of_ne (by decide), ↓reduceIte, give]
      exact (reachFrame_initVar away env name value henv hvalue).bind fun _ _ => unitResult
    | const =>
      simp only [enter, beq_false_of_ne (by decide), ↓reduceIte, give]
      exact (reachFrame_initVar away env name value henv hvalue).bind fun _ _ => unitResult
  | object props =>
    cases value with
    | undef =>
      simp only [enter]
      exact reachFrame_typeError "cannot destructure undefined or null"
    | null =>
      simp only [enter]
      exact reachFrame_typeError "cannot destructure undefined or null"
    | obj _ | bool _ | bigint _ | num _ | str _ | symbol _ | error _ _ | host _ =>
      simp only [enter]
      exact reachFrame_pure r R [] A
        (.bindProps env kind props value, [])
        (by simp [Config.Safe, Control.Safe, henv, hvalue])
  | array elements rest =>
    simp only [enter]
    refine
      (getIterator_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic
          arrayIteratorRoot value hvalue).bind fun cursor hcursor => ?_
    exact reachFrame_pure r R [] A
      (.bindElems env kind elements (some cursor) rest, [])
      (by simp [Config.Safe, Control.Safe, henv, hcursor])
  | defaultValue target init =>
    cases value with
    | undef =>
      simp only [enter]
      exact reachFrame_pure r R [] A
        (.expr env init, [.bindDefault env kind target])
        (by simp [Config.Safe, Control.Safe, Frame.nodes, henv])
    | null | bool _ | bigint _ | num _ | str _ | symbol _ | obj _ | error _ _ | host _ =>
      simp only [enter]
      exact reachFrame_pure r R [] A
        (.bind env kind target value, [])
        (by simp [Config.Safe, Control.Safe, henv, hvalue])

theorem enter_bindProps_reachFrame (env : Env) (kind : DeclKind)
    (props : List (Expr × BindingPattern)) (value : Val)
    (safe : Control.Safe A (.bindProps env kind props value)) :
    ReachFrame G r R [] A (Config.Safe A) (enter (hooks W n) (.bindProps env kind props value)) := by
  obtain ⟨henv, hvalue⟩ := safe
  cases props with
  | nil =>
    simp only [enter, give]
    exact reachFrame_pure r R [] A (.ret .unit, []) (by simp [Config.Safe, Control.Safe, Ret.Safe])
  | cons head rest =>
    obtain ⟨key, field⟩ := head
    simp only [enter]
    exact reachFrame_pure r R [] A
      (.expr env key, [.bindPropKey env kind field rest value])
      (by simp [Config.Safe, Control.Safe, Frame.nodes, henv, hvalue])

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
    exact reachFrame_pure r R [] A (.bindRest env kind cursor rest, [])
      (by simp [Config.Safe, Control.Safe, henv, hcursor])
  | cons pattern elements =>
    cases cursor with
    | none =>
      simp only [enter, Option.elim_none]
      exact reachFrame_pure r R [] A (.bindElems env kind elements none rest, [])
        (by simp [Config.Safe, Control.Safe, henv])
    | some cursor =>
      have cursorSafe : IteratorCursor.Safe A cursor := hcursor cursor (by simp)
      refine
        (iteratorStep_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic
            cursor pattern.isSome cursorSafe).bind fun result hresult => ?_
      cases result with
      | none =>
        simp only [Option.map_none, Option.getD_none]
        exact reachFrame_pure r R [] A (.bindElems env kind elements none rest, [])
          (by simp [Config.Safe, Control.Safe, henv])
      | some pair =>
        obtain ⟨value, next⟩ := pair
        have hvalue : SafeVal A value := hresult.1
        have hnext : IteratorCursor.Safe A next := hresult.2
        cases pattern with
        | none =>
          simp only [Option.map_some, Option.getD_some]
          exact reachFrame_pure r R [] A (.bindElems env kind elements (some next) rest, [])
            (by simp [Config.Safe, Control.Safe, henv, hnext])
        | some pattern =>
          simp only [Option.map_some, Option.getD_some]
          exact reachFrame_pure r R [] A
            (.bind env kind pattern value, [.bindElemGuard env kind elements (some next) rest])
            (by simp [Config.Safe, Control.Safe, Frame.nodes, henv, hvalue, hnext])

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
      exact reachFrame_pure r R [] A (.ret .unit, []) (by simp [Config.Safe, Control.Safe, Ret.Safe])
    | some pattern =>
      simp only [enter]
      refine (reachFrame_alloc (arrayObject []) (literalArray_nodes arrayRoot [] (by simp)) outside).bind
        fun array harray => ?_
      exact reachFrame_pure r R [] A (.bind env kind pattern (.obj array), [])
        (by simp [Config.Safe, Control.Safe, henv, harray])
  | some cursor =>
    have cursorSafe : IteratorCursor.Safe A cursor := hcursor cursor (by simp)
    cases rest with
    | none =>
      simp only [enter, give]
      exact
        (iteratorClose_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic
          arrayIteratorRoot cursor cursorSafe (.ok ()) trivial).bind fun _ _ =>
            reachFrame_pure r R [] A (.ret .unit, [])
              (by simp [Config.Safe, Control.Safe, Ret.Safe])
    | some pattern =>
      simp only [enter, hooks]
      refine
        (collectIterator_reachFrame away (hooks W n).call prev.calls objectRoot arrayRoot intrinsic n
          cursor cursorSafe).bind fun values hvalues => ?_
      refine
        (reachFrame_alloc (arrayObject values) (literalArray_nodes arrayRoot values hvalues) outside).bind
          fun array harray => ?_
      exact reachFrame_pure r R [] A (.bind env kind pattern (.obj array), [])
        (by simp [Config.Safe, Control.Safe, henv, harray])

end CoreJS.Machine

end

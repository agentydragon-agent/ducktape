module

public import EsmSplit.CoreJS.ConstructDispatchFrame
public import EsmSplit.CoreJS.Request.EvaluatorFrame

@[expose] public section

namespace CoreJS

variable {W : World} {α β : Type}

theorem AsyncPrefix.resolveObject_reachFrame {r R cells A} (away : Away r R A)
    (errors : NativeErrorsFramed W G r R cells A) {call : Call W}
    (framed : CallFramed G r R cells A call)
    (primitive : ∀ op args, (∀ value ∈ args, SafeVal A value) →
      ReachFrame G r R cells A (SafeVal A) (prim call op args)) :
    ObjectFramed G r R cells A call := by
  intro promise source hp hs
  have read : ReachFrame G r R cells A (SafeVal A)
      (if promise == source then Error.raiseType "Chaining cycle detected for promise #<Promise>"
        else getFrom call source (.obj source) (.str "then")) := by
    split
    · exact errors .type _
    · exact reachFrame_getFrom away call framed hs _ (safeVal_obj.2 hs) _
  unfold resolveObject
  apply read.attempt.bind
  intro result safe
  cases result with
  | error => exact settle_reachFrame away hp safe true
  | ok then_ =>
    apply (primitive _ _ ?_).bind
    · exact fun _ _ => reachFrame_pure _ _ _ _ _ (safeVal_obj.2 hp)
    · intro v hv
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hv
      rcases hv with rfl | rfl | rfl
      · exact safeVal_obj.2 hp
      · exact safeVal_obj.2 hs
      · exact safe

theorem callFn_reachFrame_of_steps {r R cells A n} (away : Away r R A)
    (errors : NativeErrorsFramed W G r R cells A)
    (prev : CallFramed G r R cells A (callFn n : Call W))
    (promiseRoot : A (.obj promiseProto)) (objectRoot : A (.obj objectProto))
    (arrayRoot : A (.obj arrayProto))
    (regexpRoot : A (.obj regexpProto))
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (conversation : ConversationFramed G r R A (converse (W := W) n))
    (reflectGet :
      ∀ args, (∀ value ∈ args, SafeVal A value) →
        ReachFrame G r R cells A (SafeVal A)
          (reflectedGetWith (W := W) (m := M W) (fun run => run) (callFn (W := W) n) args))
    (reflectSet :
      ∀ args, (∀ value ∈ args, SafeVal A value) →
        ReachFrame G r R cells A (SafeVal A)
          (reflectedSetWith (W := W) (m := M W) (fun run => run) (callFn (W := W) n) args))
    (primitive :
      ∀ op args, (∀ value ∈ args, SafeVal A value) →
        ReachFrame G r R cells A (SafeVal A)
          (prim (W := W) (callFn (W := W) n) op args))
    (run :
      ∀ f closed this args,
        Env.Safe A closed →
          SafeVal A this →
          (∀ a ∈ args, SafeVal A a) →
          ReachFrame G r R cells A (SafeVal A)
            (do
              let env ← enterFunction f closed this args
              Flow.functionResult (← execStmts n env f.body) : M W Val))
    (runAsync :
      AsyncPrefix.ObjectFramed G r R cells A (callFn n : Call W) →
      ∀ f closed this args promise,
        Env.Safe A closed →
          SafeVal A this →
          (∀ a ∈ args, SafeVal A a) →
          A (.obj promise) →
          ReachFrame G r R cells A (fun result => ∀ value, result = some value → SafeVal A value)
            (do runAsyncBody (callFn n) (execStmts n) promise (← enterFunction f closed this args) f.body : M W (Option Val))) :
    CallFramed G r R cells A (callFn (n + 1) : Call W) := by
  intro callee this args hc ht ha
  by_cases reflectedGet : callee = .host IntrinsicName.reflectGet
  · subst callee
    exact reflectGet args ha
  by_cases reflectedSet : callee = .host IntrinsicName.reflectSet
  · subst callee
    exact reflectSet args ha
  by_cases native : callee = .host Object.definePropertiesHandle
  · subst callee
    exact primitive .defineProperties args ha
  by_cases reflected : callee = .host IntrinsicName.reflectDefineProperty
  · subst callee
    exact primitive .reflectDefineProperty args ha
  by_cases define : callee = .host Object.definePropertyHandle
  · subst callee
    exact primitive .defineProperty args ha
  by_cases read : callee = .host IntrinsicName.objectGetOwnPropertyDescriptor
  · subst callee
    exact primitive .getOwnPropertyDescriptor args ha
  have regular : callFn (W := W) (n + 1) callee this args =
      withArgumentsTag (callFn n) callee this
        (withKeyReflection (callFn n) callee (args.headD .undef)
          (dispatchCall (fun run => run) (runLocalCall (callFn n) (execStmts n)) (converse n) callee this args)) := by
    cases callee with
    | host name =>
      have notReflectGet : name ≠ IntrinsicName.reflectGet :=
        fun same => reflectedGet (congrArg Val.host same)
      have notReflectSet : name ≠ IntrinsicName.reflectSet :=
        fun same => reflectedSet (congrArg Val.host same)
      have different : name ≠ Object.definePropertiesHandle :=
        fun same => native (congrArg Val.host same)
      have notReflected : name ≠ IntrinsicName.reflectDefineProperty :=
        fun same => reflected (congrArg Val.host same)
      have notDefine : name ≠ Object.definePropertyHandle :=
        fun same => define (congrArg Val.host same)
      have notRead : name ≠ IntrinsicName.objectGetOwnPropertyDescriptor :=
        fun same => read (congrArg Val.host same)
      simp [callFn, notReflectGet, notReflectSet, different, notReflected, notDefine, notRead]
    | _ => rfl
  rw [regular]
  apply reachFrame_withArgumentsTag away (callFn n) prev callee this ht
  apply reachFrame_withKeyReflection away errors arrayRoot outside (callFn n) prev
  · cases args with
    | nil => simp [SafeVal, Val.nodes]
    | cons target rest => exact ha target (by simp)
  refine dispatchCall_reachFrame away errors objectRoot arrayRoot regexpRoot outside conversation
    (runLocalCall (callFn n) (execStmts n)) ?_ callee this args hc ht ha
  intro f closed self vs caps hs hv
  unfold runLocalCall
  split
  · have framed := AsyncPrefix.resolveObject_reachFrame away errors prev primitive
    exact AsyncPrefix.invokeBody_reachFrame away promiseProto promiseRoot outside framed
      fun promise hp => runAsync framed f closed self vs promise caps hs hv hp
  · exact run f closed self vs caps hs hv

/-- Constructor dispatch preserves reachability through allocation, argument evaluation and smaller calls. -/
theorem constructTarget_reachFrame_of_steps {r R cells A n} (away : Away r R A)
    (errors : NativeErrorsFramed W G r R cells A)
    (iteratorRoot : A (.obj arrayIteratorProto)) (root : A (.obj objectProto))
    (collectionRoot : ∀ k, A (.obj (collectionProto k)))
    (arrayRoot : A (.obj arrayProto)) (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (regexpRoot : A (.obj regexpProto))
    (allocate :
      ∀ o : Obj,
        (∀ node ∈ o.nodes, A node) →
          ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    (getter :
      CallFramed G r R cells A (callFn n : Call W))
    (conversation : ConversationFramed G r R A (converse (W := W) n))
    (fields :
      ∀ env a fs,
        Env.Safe A env →
          A (.obj a) → ReachFrame G r R cells A (fun _ => True) (evalFields n env a fs : M W Unit))
    (enter :
      ∀ f closed this args target,
        Env.Safe A closed →
          SafeVal A this →
          (∀ a ∈ args, SafeVal A a) →
          SafeVal A target →
          ReachFrame G r R cells A (fun env => Env.Safe A env)
            (enterFunction f closed this args target : M W Env))
    (stmts :
      ∀ env ss,
        Env.Safe A env →
          ReachFrame G r R cells A (fun flow => ∀ v, flow = .ret v → SafeVal A v)
            (execStmts n env ss : M W Flow))
    (evalArgsFrame :
      ∀ env es,
        Env.Safe A env →
          ReachFrame G r R cells A (fun vs => ∀ v ∈ vs, SafeVal A v)
            (evalArgs n env es : M W (List Val)))
    (smaller :
      ∀ target callee args,
        SafeVal A target →
          SafeVal A callee →
          (∀ a ∈ args, SafeVal A a) →
          ReachFrame G r R cells A (SafeVal A) (constructTarget n target callee args : M W Val))
    (target callee : Val) (args : List Val) (safeTarget : SafeVal A target)
    (safeCallee : SafeVal A callee) (safeArgs : ∀ a ∈ args, SafeVal A a) :
    ReachFrame G r R cells A (SafeVal A) (constructTarget (n + 1) target callee args : M W Val) := by
  simp only [constructTarget]
  exact dispatchConstruct_reachFrame away errors iteratorRoot root collectionRoot arrayRoot intrinsic
    regexpRoot allocate getter conversation fields enter stmts evalArgsFrame smaller
    target callee args safeTarget safeCallee safeArgs

theorem CallFramed.getter {r R cells A} {call : Call W} (hf : CallFramed G r R cells A call)
    (f base : Val) (safe : SafeVal A f) (recv : SafeVal A base) :
    ReachFrame G r R cells A (SafeVal A) (call f base []) :=
  hf f base [] safe recv (by simp)

theorem CallFramed.setter {r R cells A} {call : Call W} (hf : CallFramed G r R cells A call)
    (f base value : Val) (sf : SafeVal A f) (sb : SafeVal A base) (sv : SafeVal A value) :
    ReachFrame G r R cells A (SafeVal A) (call f base [value]) :=
  hf f base [value] sf sb fun _ h => List.mem_singleton.mp h ▸ sv

end CoreJS

end

module

public import EsmSplit.CoreJS.MachineExtentHost

@[expose] public section

namespace CoreJS.Machine.Extent

variable {W : World}

private theorem lookup (a : Addr) (k : PropertyKey) : Extent (lookupProp a k : M W _) := by
  intro s
  unfold lookupProp
  repeat' split
  all_goals exact ⟨rfl, rfl⟩

private theorem inspect (v : Val) : Extent (inspectProxy v : M W _) := fun _ => ⟨rfl, rfl⟩

private theorem target (v : Val) : Extent (proxyCallTarget v : M W _) := by
  unfold proxyCallTarget
  repeat' first | with_reducible exact inspect _ | with_reducible exact lookup _ _ | extent_step

private theorem generator (f : Addr) (this : Val) (args : List Val) :
    Extent (startGenerator f this args : M W _) := by
  unfold startGenerator
  repeat' extent_step

theorem hostInvoke {opaqueBody : Nat → List (Option Addr) → Told → M W Val}
    (conversation : ∀ code cells told, Extent (opaqueBody code cells told))
    (descriptors : ∀ v, Extent (getOwnPropertyDescriptors v : M W _))
    (own : ∀ v k, Extent (objectHasOwn v k : M W _))
    (collection : ∀ op v args, Extent (CollectionCall.run op v args : M W _))
    (host : ∀ name v args prep, Extent (hostCallWith name v args prep : M W _))
    (name : String) (this : Val) (args : List Val) :
    Extent (CoreJS.hostInvoke (fun run => run) opaqueBody name this args) := by
  unfold CoreJS.hostInvoke
  dsimp only
  repeat' first
    | with_reducible exact descriptors _
    | with_reducible exact own _ _
    | with_reducible exact collection _ _ _
    | with_reducible exact host _ _ _ _
    | with_reducible exact conversation _ _ _
    | with_reducible exact toW _
    | with_reducible exact mapM toW _
    | extent_step

/-- [Call](https://tc39.es/ecma262/#sec-call) in the shared dispatcher.
The resolved callee may be a proxy target or a handed closure. -/
theorem dispatchCall {localBody : Func → Env → Val → List Val → M W Val}
    {opaqueBody : Nat → List (Option Addr) → Told → M W Val}
    (localRun : ∀ f env this args, Extent (localBody f env this args))
    (conversation : ∀ code cells told, Extent (opaqueBody code cells told))
    (invoke : ∀ name this args, Extent (CoreJS.hostInvoke (fun run => run) opaqueBody name this args))
    (f this : Val) (args : List Val) :
    Extent (CoreJS.dispatchCall (fun run => run) localBody opaqueBody f this args) := by
  unfold CoreJS.dispatchCall dispatchCallWithDeferred
  dsimp only
  repeat' first
    | with_reducible exact target _
    | with_reducible exact generator _ _ _
    | with_reducible exact localRun _ _ _ _
    | with_reducible exact invoke _ _ _
    | with_reducible exact conversation _ _ _
    | with_reducible exact toW _
    | with_reducible exact mapM toW _
    | extent_step

private theorem continuation (f : Val) : Extent (continuation? f : M W _) := by
  unfold continuation?
  repeat' extent_step

theorem dispatch {call : Call W} {run : Config → M W Ret}
    {opaqueBody : Nat → List (Option Addr) → Told → M W Val}
    (activate : ∀ p c, Extent (asyncActivation call run p c))
    (localRun : ∀ f env this args, Extent (suspendingLocalCall call run f env this args))
    (conversation : ∀ code cells told, Extent (opaqueBody code cells told))
    (invoke : ∀ name this args, Extent (CoreJS.hostInvoke (fun run => run) opaqueBody name this args))
    (f this : Val) (args : List Val) : Extent (Machine.dispatch call run opaqueBody f this args) := by
  unfold Machine.dispatch
  refine (continuation f).bind ?_
  rintro (_ | ⟨k, p, rejected⟩)
  · exact dispatchCall localRun conversation invoke _ _ _
  · exact activate _ _

theorem withKeyReflection {call : Call W}
    (keys : ∀ proxy, Extent (proxyOwnKeys call proxy))
    (array : ∀ vs, Extent (constructArray vs : M W _))
    (f target : Val) {fallback : M W Val} (rest : Extent fallback) :
    Extent (CoreJS.withKeyReflection call f target fallback) := by
  unfold CoreJS.withKeyReflection
  repeat' first
    | with_reducible exact rest
    | with_reducible exact inspect _
    | with_reducible exact keys _
    | with_reducible exact array _
    | extent_step

theorem withArgumentsTag {call : Call W}
    (reads : ∀ a receiver k, Extent (getFrom call a receiver k))
    (f this : Val) {fallback : M W Val} (rest : Extent fallback) :
    Extent (CoreJS.withArgumentsTag call f this fallback) := by
  unfold CoreJS.withArgumentsTag
  split
  · refine bind (fun _ => ⟨rfl, rfl⟩) ?_
    rintro (_ | a)
    · exact rest
    · refine (reads _ _ _).bind ?_
      intro v
      cases v <;> simp only [argumentsTagResult] <;> extent_step
  · exact rest

theorem call_succ (n : Nat) (ih : Runners W n)
    (activate : ∀ p c, Extent (asyncActivation (Machine.call n) (Machine.run n) p c : M W _))
    (localRun : ∀ f env this args, Extent (suspendingLocalCall (Machine.call n) (Machine.run n)
      f env this args : M W _))
    (invoke : ∀ name this args, Extent (CoreJS.hostInvoke (fun run => run)
      (Machine.converse n) name this args : M W _))
    (reads : ∀ a receiver k, Extent (getFrom (Machine.call n) a receiver k : M W _))
    (keys : ∀ proxy, Extent (proxyOwnKeys (Machine.call n) proxy : M W _))
    (array : ∀ vs, Extent (constructArray vs : M W _))
    (set : ∀ vs, Extent (reflectedSetWith (fun run => run) (Machine.call n) vs : M W _))
    (get : ∀ vs, Extent (reflectedGetWith (fun run => run) (Machine.call n) vs : M W _))
    (primitive : ∀ p vs, Extent (prim (Machine.call n) p vs : M W _))
    (f this : Val) (args : List Val) : Extent (Machine.call (n+1) f this args : M W _) := by
  have regular := dispatch activate localRun ih.converse invoke
  unfold Machine.call
  split <;> simp_all only [Nat.succ.injEq, Nat.succ_ne_zero] <;> subst_vars
  all_goals first
    | exact set _
    | exact get _
    | exact primitive _ _
    | exact withArgumentsTag reads _ _ (withKeyReflection keys array _ _ (regular _ _ _))
    | exact regular _ _ _

private theorem numeric (v : Val) : Extent (readNumericArray v : M W _) := by
  unfold readNumericArray readDenseArray readDenseArrayWith checkArrayIteratorNext checkOwnDataMethod
  repeat' first
    | with_reducible exact lookup _ _
    | with_reducible refine mapM (fun _ => ?_) _
    | extent_step
    | dsimp only

private theorem setEntries (v : Val) : Extent (readSet v : M W _) := by
  cases v <;> simp only [readSet] <;> repeat' extent_step

private theorem opaqueFunction (code part : Nat) (cells : List (Option Addr)) (name : DisplayName)
    (length : Nat) (constructor : Bool) :
    Extent (makeOpaque code part cells name length constructor : M W _) := by
  have init (a : Addr) (f : Obj → Obj) : Extent (initializeObj a f : M W Unit) := by
    intro s
    unfold initializeObj
    split
    · exact modifyObj a f s
    · exact ⟨rfl, rfl⟩
  unfold makeOpaque addPrototype
  repeat' first | with_reducible exact init _ _ | extent_step

private theorem allocateError (kind : Option NativeErrorKind) (msg : Option JSString) :
    Extent (Error.allocate kind msg : M W _) := by
  unfold Error.allocate
  repeat' extent_step

theorem requests {call : Call W} {construct : Val → List Val → M W Val}
    (calls : ∀ f this args, Extent (call f this args))
    (news : ∀ f args, Extent (construct f args))
    (reads : ∀ v k, Extent (getProp call v k))
    (writes : ∀ v k x, Extent (setProp call v k x))
    (deletes : ∀ v k, Extent (deleteProp v k : M W _))
    (has : ∀ k v, Extent (hasProp k v : M W _))
    (keys : ∀ v, Extent (ownKeys v : M W _))
    (primitive : ∀ p args, Extent (prim call p args))
    (code : Nat) (cells : List (Option Addr)) (req : Request) :
    Extent (perform call construct code cells req) := by
  cases req <;> simp only [perform, requestCall, requestGet, opaqueCell, readCell, writeCell]
  all_goals repeat' first
    | with_reducible exact toW _
    | with_reducible exact fromW _
    | with_reducible exact mapM fromW _
    | with_reducible exact calls _ _ _
    | with_reducible exact news _ _
    | with_reducible exact reads _ _
    | with_reducible exact writes _ _ _
    | with_reducible exact deletes _ _
    | with_reducible exact has _ _
    | with_reducible exact keys _
    | with_reducible exact primitive _ _
    | with_reducible exact numeric _
    | with_reducible exact setEntries _
    | with_reducible exact opaqueFunction _ _ _ _ _ _
    | with_reducible exact allocateError _ _
    | extent_step
    | unfold requireObj

/-- Each request may call back or throw. The next host turn sees the
resulting state and reply; neither the request nor the reply is fixed. -/
theorem conversation {request : Request → M W Told} {next : Told → M W Val}
    (performRequest : ∀ req, Extent (request req)) (more : ∀ reply, Extent (next reply))
    (told : Told) : Extent (conversationStep (fun run => run) CoreJS.attempt request next told) := by
  unfold conversationStep
  refine (ofFrames fun r => frames_talk r _ told).bind ?_
  intro req
  split
  · exact fromW _
  · exact (fromW _).bind fun _ => throwVal _
  · exact fun _ => ⟨rfl, rfl⟩
  · exact (performRequest _).attempt.bind fun answer =>
      (ofFrames fun r => frames_toldOf r _ answer).bind more

theorem converse_succ (n : Nat) (ih : Runners W n)
    (reads : ∀ v k, Extent (getProp (Machine.call n) v k : M W _))
    (writes : ∀ v k x, Extent (setProp (Machine.call n) v k x : M W _))
    (deletes : ∀ v k, Extent (deleteProp v k : M W _))
    (has : ∀ k v, Extent (hasProp k v : M W _))
    (keys : ∀ v, Extent (ownKeys v : M W _))
    (primitive : ∀ p args, Extent (prim (Machine.call n) p args : M W _))
    (code : Nat) (cells : List (Option Addr)) (told : Told) :
    Extent (Machine.converse (n+1) code cells told : M W Val) :=
  conversation (requests ih.call (fun f args => ih.construct f f args) reads writes deletes has keys
    primitive code cells) (ih.converse code cells) told

end CoreJS.Machine.Extent

end

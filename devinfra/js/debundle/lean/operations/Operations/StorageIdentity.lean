module

public import Operations.NodeVm
public import EsmSplit.CoreJS.ObjectIdentity
public import EsmSplit.CoreJS.WeakMapToString

public section

namespace EsmSplit.Approaches.Operations

open CoreJS

/-- Only a measured storage allocation can take the new identity path.
A view also requires a current buffer containing the whole window. -/
theorem storageIdentity_sound {o : NodeObservations} {s : ECMAScriptStartup.RealmState}
    {msg : Told} {name : String} (hit : o.storageIdentity s msg = some name) :
    (∃ receiver, msg = .host IntrinsicName.object receiver [.host name] false) ∧
    .arrayBuffer ∈ o.globals ∧
    ((∃ i b, TypedArrays.backing? s.memory name = some (i, b)) ∨
     (.dataView ∈ o.globals ∧ ∃ v b, DataView.lookup s.dataViews name = some v ∧
       s.memory.buffers[v.buffer]? = some b ∧ v.byteOffset + v.byteLength ≤ b.size)) := by
  unfold NodeObservations.storageIdentity at hit
  split at hit
  · rename_i fn receiver arg
    by_cases accepted : fn == IntrinsicName.object && o.liveStorage s arg
    case neg => simp [accepted, guard, failure] at hit
    simp [accepted, guard] at hit
    subst arg
    simp [NodeObservations.liveStorage] at accepted
    obtain ⟨rfl, h, live⟩ := accepted
    refine ⟨⟨_, rfl⟩, h, ?_⟩
    rcases live with found | ⟨view, found⟩
    · left
      obtain ⟨⟨i,b⟩, ok⟩ := Option.isSome_iff_exists.mp found
      exact ⟨i, b, ok⟩
    · right
      obtain ⟨b, ok⟩ := Option.isSome_iff_exists.mp found
      obtain ⟨v, id, storage⟩ := Option.bind_eq_some_iff.mp ok
      exact ⟨view, v, b, id, DataView.storage_iff.mp storage⟩
  · contradiction

/-- One unit enters the call and another enters the host conversation.
The return preserves the entire state, including pending frames and bytes. -/
theorem callFn_storageIdentity {ps : List HostPromise} {o : NodeObservations} {facts : HostPremises}
    (s : State (facts.specialize (nodeVmWorld ps o))) (name : String)
    (live : (o.guarded ps).liveStorage s.world.state name = true) (n : Nat) :
    callFn (n + 2) (.host IntrinsicName.object) .undef [.host name] s = .ok (.host name) s := by
  let msg := Told.host IntrinsicName.object (.prim .undef) [.host name] false
  have keep : (facts.specialize (nodeVmWorld ps o)).talk msg s.world.state =
      (nodeVmBase ps (o.guarded ps)).talk msg s.world.state := by
    apply Classical.byContradiction
    intro changed
    obtain ⟨_, _, eq⟩ := NativeSource.dispatch (observed := o.sources)
      (base := (o.guarded ps).install (nodeVmBase ps (o.guarded ps))) (facts := facts) (s := s.world.state) changed
    simp [msg] at eq
  have hit : (o.guarded ps).storageIdentity s.world.state msg = some name := by
    simp [msg, NodeObservations.storageIdentity, live, guard]
  have answer : talk msg s = .ok (.done (.host name)) s := by
    simp only [talk, keep, nodeVmBase, hit]
  rw [callFn_object]
  split
  · rfl
  · change converse (n + 1) hostCode [] msg s = _
    rw [converse]
    simp only [conversationStep, M.bind_apply, answer]
    rfl

/-- An inherited tag answer needs a separate prototype observation
and a window backed by the current realm at the time of the query. -/
theorem viewTag_present {o : NodeObservations} {s : ECMAScriptStartup.RealmState} {name : String}
    (hit : o.viewTag s name = some .present) :
    o.dataViewPrototypeTag = true ∧ .arrayBuffer ∈ o.globals ∧ .dataView ∈ o.globals ∧
      ∃ v b, DataView.lookup s.dataViews name = some v ∧
        s.memory.buffers[v.buffer]? = some b ∧ v.byteOffset + v.byteLength ≤ b.size := by
  by_cases enabled : o.globals.contains .arrayBuffer && o.globals.contains .dataView
  case neg =>
    simp only [NodeObservations.viewTag, guard, enabled] at hit
    cases hit
  simp only [NodeObservations.viewTag, enabled, guard, ↓reduceIte] at hit
  cases id : DataView.lookup s.dataViews name with
  | none => simp [id] at hit
  | some v =>
    cases storage : v.storage s.memory with
    | none => simp [id, storage] at hit
    | some b =>
      have measured : o.dataViewPrototypeTag = true := by
        cases tag : o.dataViewPrototypeTag <;> simp [id, storage, tag] at hit ⊢
      simp at enabled
      exact ⟨measured, enabled.1, enabled.2, v, b, rfl, DataView.storage_iff.mp storage⟩

/-- The original method and exact symbol use the live descriptor without
exporting a symbol, invoking a getter, or handing out another handle. -/
theorem callFn_viewOwnTag {W : World} (s : State W) (n : Nat) (name : String)
    (measured : W.dataViewTag name s.world.state = some .present) :
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.host name, .symbol (.wellKnown .toStringTag)] s = .ok (.bool false) s := by
  let receiver := Val.host IntrinsicName.objectHasOwnProperty
  let args := [Val.host name, .symbol (.wellKnown .toStringTag)]
  have answer : hostAnswers s IntrinsicName.functionCall receiver args = true := by
    simp [hostAnswers, receiver, args, viewOwnTagCall]
  change hostInvoke (fun run => run) (converse n) IntrinsicName.functionCall receiver args s = _
  have localCall : CollectionCall.local? IntrinsicName.functionCall receiver args = none := rfl
  simp only [hostInvoke, localCall, M.bind_apply, getState, answer,
    show IntrinsicName.resumesGenerator IntrinsicName.functionCall = false from rfl, Bool.and_false,
    show (IntrinsicName.functionCall == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (IntrinsicName.functionCall == Object.hasOwnHandle) = false from rfl, Bool.false_eq_true, ↓reduceIte]
  change viewOwnTag receiver args s = _
  simp [viewOwnTag, receiver, args, viewOwnTagCall, measured]

/-- A catch block cannot turn missing descriptor evidence, a different
receiver or another symbol into a normal execution. -/
theorem strictHostSymbolWrite_refused {W : World} (s : State W) (call : Call W)
    (name : String) (key : SymbolId) (v : Val)
    (unmatched : ¬ (key = .wellKnown .toStringTag ∧ W.dataViewTag name s.world.state = some .present)) :
    attempt (setProp call (.host name) (.symbol key) v) s =
      .unknown (.model (if key.keyable then s!"a symbol property of host value {name} is written"
        else "a well-known symbol no modeled operation honors, as a property key")) s := by
  change attempt (do match ← toKey (.symbol key) with
    | .str k => setHostProperty name k v
    | .symbol id => strictHostSymbolWrite name id : M W Unit) s = _
  cases keyable : key.keyable
  · simp [attempt, toKey, keyable, lift, bind, unknown]
  simp only [toKey, keyable, if_true]
  change attempt (strictHostSymbolWrite name key) s = _
  have refused : strictHostSymbolWrite name key s =
      .unknown (.model s!"a symbol property of host value {name} is written") s := by
    unfold strictHostSymbolWrite
    split
    · exact absurd ⟨rfl, by assumption⟩ unmatched
    · rfl
  simp only [attempt, refused]

/-- Catching the failed strict write leaves the entire post-RHS state in
place. Aliases still see the inherited value and no own property. -/
theorem strictViewTag_frame {W : World} (s : State W) (n : Nat) (name : String) (v : Val)
    (measured : W.dataViewTag name s.world.state = some .present) :
    attempt (setProp (callFn n) (.host name) (.symbol (.wellKnown .toStringTag)) v) s =
        .ok (.error (.error .type "cannot assign to read only property Symbol.toStringTag")) s ∧
    getProp (callFn n) (.host name) (.symbol (.wellKnown .toStringTag)) s = .ok (.str "DataView") s ∧
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.host name, .symbol (.wellKnown .toStringTag)] s = .ok (.bool false) s := by
  refine ⟨?_, ?_, callFn_viewOwnTag s n name measured⟩
  · change attempt (strictHostSymbolWrite name (.wellKnown .toStringTag)) s = _
    simp [attempt, strictHostSymbolWrite, measured, throwErr, throwVal]
  · change readHostSymbol name (.wellKnown .toStringTag) s = _
    simp [readHostSymbol, measured]

/-- PutValue consults the descriptor *after* the RHS and preserves every
effect up to that point, including writes through other views. -/
theorem assign_viewTag {W : World} {s mid post : State W} {env : Env} {n : Nat}
    {target : Target} {rhs : Expr} {name : String} {v : Val}
    (ref : evalTarget n env target s = .ok (.prop (.host name) (.symbol (.wellKnown .toStringTag))) mid)
    (value : evalExpr n env rhs mid = .ok v post)
    (measured : W.dataViewTag name post.world.state = some .present) :
    evalExpr (n + 1) env (.assign target rhs) s =
      .throw (.error .type "cannot assign to read only property Symbol.toStringTag") post := by
  have put : putRef (callFn n) env (.prop (.host name) (.symbol (.wellKnown .toStringTag))) v post =
      .throw (.error .type "cannot assign to read only property Symbol.toStringTag") post := by
    change strictHostSymbolWrite name (.wellKnown .toStringTag) post = _
    simp [strictHostSymbolWrite, measured, throwErr, throwVal]
  rw [evalExpr]
  simp only [M.bind_apply, ref, value, put]

/-- A throwing RHS bypasses descriptor checks and the assignment error. -/
theorem assign_viewTag_rhs_throw {W : World} {s mid post : State W} {env : Env} {n : Nat}
    {target : Target} {rhs : Expr} {name : String} {reason : Val}
    (ref : evalTarget n env target s = .ok (.prop (.host name) (.symbol (.wellKnown .toStringTag))) mid)
    (abrupt : evalExpr n env rhs mid = .throw reason post) :
    evalExpr (n + 1) env (.assign target rhs) s = .throw reason post := by
  rw [evalExpr]
  simp only [M.bind_apply, ref, abrupt]

/-- No other receiver, call shape or unchecked tag gets this reply. -/
theorem viewToString_sound {o : NodeObservations} {s : ECMAScriptStartup.RealmState}
    {msg : Told} {result : WVal} (hit : o.viewToString s msg = some result) :
    result = .prim (.str "[object DataView]") ∧ ∃ name,
      msg = .host Object.prototypeToStringHandle (.host name) [] false ∧ o.viewTag s name = some .present := by
  unfold NodeObservations.viewToString at hit
  split at hit
  · rename_i fn name
    by_cases method : fn == Object.prototypeToStringHandle
    case neg => simp [guard, method, failure] at hit
    cases tag : o.viewTag s name with
    | none => simp [guard, method, tag] at hit
    | some kind =>
      cases kind <;> simp [guard, method, tag] at hit
      exact ⟨hit.symm, name, by rw [eq_of_beq method], tag⟩
  · contradiction

/-- Once the evaluator delegates a non-callable receiver, the original
method returns the inherited string without changing any frame or byte. -/
theorem callFn_viewToString {ps : List HostPromise} {o : NodeObservations} {facts : HostPremises}
    (s : State (facts.specialize (nodeVmWorld ps o))) (name : String) (n : Nat)
    (delegates : callableToStringEligible s (.host name) [] = false)
    (measured : (o.guarded ps).viewTag s.world.state name = some .present) :
    callFn (n + 2) (.host Object.prototypeToStringHandle) (.host name) [] s =
      .ok (.str "[object DataView]") s := by
  let msg := Told.host Object.prototypeToStringHandle (.host name) [] false
  have keep : (facts.specialize (nodeVmWorld ps o)).talk msg s.world.state =
      (nodeVmBase ps (o.guarded ps)).talk msg s.world.state := by
    apply Classical.byContradiction
    intro changed
    obtain ⟨_, _, eq⟩ := NativeSource.dispatch (observed := o.sources)
      (base := (o.guarded ps).install (nodeVmBase ps (o.guarded ps))) (facts := facts) (s := s.world.state) changed
    simp [msg, show Object.prototypeToStringHandle ≠ IntrinsicName.functionPrototypeToString by decide] at eq
  have hit : (o.guarded ps).viewToString s.world.state msg = some (.prim (.str "[object DataView]")) := by
    simp [msg, NodeObservations.viewToString, guard, measured]
  have answer : talk msg s = .ok (.done (.prim (.str "[object DataView]"))) s := by
    have skip : (o.guarded ps).storageIdentity s.world.state msg = none := rfl
    simp only [talk, keep, nodeVmBase, skip, hit]
  rw [callFn_objectToString]
  simp only [strictArgumentsReceiver, delegates, Bool.false_eq_true, ↓reduceIte]
  change converse (n + 1) hostCode [] msg s = _
  rw [converse]
  simp only [conversationStep, M.bind_apply, answer]
  rfl

end EsmSplit.Approaches.Operations

end

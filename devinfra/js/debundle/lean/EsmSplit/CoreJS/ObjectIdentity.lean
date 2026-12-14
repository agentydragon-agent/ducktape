module

public import EsmSplit.CoreJS.Eval
import EsmSplit.CoreJS.ClassOrigin

public section

namespace CoreJS

variable {W : World}

/-- A heap argument needs a live non-proxy object, either callable or
ordinary (with or without a Promise slot), or strict arguments or a keyed
collection without Promise slots. A primitive, dangling address or
unclassified host handle cannot supply this evidence. -/
theorem objectIdentityEligible_iff (s : State W) (arg : Val) :
    objectIdentityEligible s arg = true ↔
      (∃ name, arg = .host name ∧ knownHostFunction W name = true) ∨
      (∃ a o, arg = .obj a ∧ s.objAt a = some o ∧ o.proxy = none ∧
        (o.code.isSome = true ∨ o.kind = .ordinary ∨ ((o.strictArguments = true ∨
          o.mapData.isSome = true ∨ o.setData.isSome = true ∨ o.weakSetData.isSome = true ∨
          o.kind = .weakMap) ∧ o.promise = none))) := by
  cases arg with
  | obj a =>
    cases found : s.objAt a <;> simp [objectIdentityEligible, found, or_assoc]
  | _ => simp [objectIdentityEligible]

theorem hostAnswers_object (s : State W) (this : Val) (args : List Val) :
    hostAnswers s IntrinsicName.object this args = objectIdentityEligible s (args.headD .undef) := by
  have untyped : IntrinsicName.object.startsWith "get TypedArray.prototype." = false :=
    String.startsWith_string_eq_false_iff.mpr (by decide)
  have skipped : regexpWordReplaceEligible s IntrinsicName.object this args = false := by
    unfold regexpWordReplaceEligible
    split <;> rfl
  unfold hostAnswers
  rw [untyped, skipped]
  cases objectIdentityEligible s (args.headD .undef) <;> rfl

/-- The actual ordinary dispatcher returns the first argument unchanged,
without even handing the world a handle. Otherwise it runs the original
conversation with the full receiver and argument list. -/
theorem callFn_object (s : State W) (n : Nat) (this : Val) (args : List Val) :
    callFn (n + 1) (.host IntrinsicName.object) this args s =
      if objectIdentityEligible s (args.headD .undef) then .ok (args.headD .undef) s
      else (do
        let receiver ← toW this
        let argv ← args.mapM toW
        converse n hostCode [] (.host IntrinsicName.object receiver argv false)) s := by
  have other : CollectionCall.local? IntrinsicName.object this args = none := by cases this <;> rfl
  change hostInvoke (fun run => run) (converse n) IntrinsicName.object this args s = _
  simp only [hostInvoke, other, M.bind_apply, getState, hostAnswers_object,
    show IntrinsicName.resumesGenerator IntrinsicName.object = false from rfl, Bool.and_false,
    show (IntrinsicName.object == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (IntrinsicName.object == Object.hasOwnHandle) = false from rfl, Bool.false_eq_true, ↓reduceIte]
  change (if objectIdentityEligible s (args.headD .undef) then objectIdentity (args.headD .undef)
    else _) s = _
  cases h : objectIdentityEligible s (args.headD .undef) <;>
    simp only [Bool.false_eq_true, ↓reduceIte, objectIdentity, h, M.bind_apply]

/-- The state is the one after evaluating every argument. No prototype,
descriptor, getter, host handle or fresh object is needed for this call. -/
theorem callFn_object_ordinary {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (ordinary : o.kind = .ordinary)
    (n : Nat) (this : Val) (rest : List Val) :
    callFn (n + 1) (.host IntrinsicName.object) this (.obj a :: rest) s = .ok (.obj a) s := by
  rw [callFn_object]
  simp [objectIdentityEligible, found, ordinary, Obj.proxy, ObjKind.proxy?]

/-- Conversion preserves the entire post-argument state, including the
world's reaction records and the exact pending, fulfilled or rejected
slot. Settling through the alias has the original settlement semantics. -/
theorem callFn_object_promise {s : State W} {a : Addr} {o : Obj} {slot : PromiseSlot}
    (found : s.objAt a = some o) (ordinary : o.kind = .ordinary) (live : o.promise = some slot)
    (n : Nat) (this : Val) (rest : List Val) (reject : Bool) (value : Val) :
    callFn (n + 1) (.host IntrinsicName.object) this (.obj a :: rest) s = .ok (.obj a) s ∧
    (s.objAt a).bind Obj.promise = some slot ∧
    (do
      let alias ← callFn (n + 1) (.host IntrinsicName.object) this (.obj a :: rest)
      prim (callFn n) (.settlePromise reject) [alias, value] : M W Val) s =
        prim (callFn n) (.settlePromise reject) [.obj a, value] s := by
  have same := callFn_object_ordinary found ordinary n this rest
  exact ⟨same, by simp [found, live], by simp only [M.bind_apply, same]⟩

/-- All represented collection slots, including populated ones, keep
the original address and the entire post-argument state. -/
theorem callFn_object_collection {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (noPromise : o.promise = none)
    (slots : (∃ entries, o.kind = .map entries) ∨ (∃ keys, o.kind = .set keys) ∨
      (∃ members, o.kind = .weakSet members))
    (n : Nat) (this : Val) (rest : List Val) :
    callFn (n + 1) (.host IntrinsicName.object) this (.obj a :: rest) s = .ok (.obj a) s := by
  rw [callFn_object]
  rcases slots with ⟨_, h⟩ | ⟨_, h⟩ | ⟨_, h⟩ <;>
    simp [objectIdentityEligible, found, h, noPromise, Obj.proxy, ObjKind.proxy?,
      Obj.mapData, Obj.setData, Obj.weakSetData]

/-- The empty intrinsic constructor installs the marker in the heap.
Neither copying its prototype nor defining a tag on an ordinary object
can supply that slot. No WeakMap entries are exposed. -/
theorem weakMap_allocated {s t : State W} {a : Addr}
    (allocated : alloc (collectionObject .weakMap) s = .ok a t) :
    constructEmptyWeakMap .undef s = .ok (.obj a) t ∧
    t.objAt a = some (collectionObject .weakMap) ∧
    (collectionObject .weakMap).kind = .weakMap := by
  refine ⟨?_, alloc_objAt allocated, rfl⟩
  change (alloc (collectionObject .weakMap) >>= fun addr => pure (Val.obj addr)) s = _
  rw [M.bind_apply, allocated]
  rfl

theorem ordinary_tag_copy {proto : Option Addr} {props : List (PropertyKey × Property)} :
    ({proto, props} : Obj).supportsObjectTag = false := rfl

/-- A subsequent operation (including mutating the private slots) runs
exactly as on the original. Unknown operations remain unknown. -/
theorem object_collection_alias {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (noPromise : o.promise = none)
    (slots : (∃ entries, o.kind = .map entries) ∨ (∃ keys, o.kind = .set keys) ∨
      (∃ members, o.kind = .weakSet members))
    (n : Nat) (this : Val) (rest : List Val) (op : CollectionCall) (args : List Val) :
    (do
      let alias ← callFn (n + 1) (.host IntrinsicName.object) this (.obj a :: rest)
      op.run alias args : M W Val) s = op.run (.obj a) args s := by
  simp only [M.bind_apply, callFn_object_collection found noPromise slots]

/-- Resolve the original operations first. Preventing extensions through
the returned alias changes the object at the original address. Reading
through that address observes the change. The write is in a non-root
region, so it cannot violate a sealed intrinsic or root-key promise. -/
theorem callFn_object_preventExtensions {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (ordinary : o.kind = .ordinary)
    (outside : a.region ≠ 0) (n : Nat) (this : Val) (rest : List Val) :
    ∃ t, (do
      let alias ← callFn (n + 1) (.host IntrinsicName.object) this (.obj a :: rest)
      callFn (n + 1) (.host Object.preventExtensionsHandle) (.host IntrinsicName.object) [alias] : M W Val) s =
        .ok (.obj a) t ∧
      callFn (n + 1) (.host Object.isExtensibleHandle) (.host IntrinsicName.object) [.obj a] t =
        .ok (.bool false) t ∧
      t.objAt a = some (o.withWrite Obj.preventExtensions) ∧ t.cells = s.cells ∧ t.world = s.world ∧
      ∀ b, b ≠ a → t.objAt b = s.objAt b := by
  let t := { s with heap := s.heap.modify a.region (·.modify a.index (Obj.withWrite Obj.preventExtensions)) }
  have write : modifyObj a (Obj.withWrite Obj.preventExtensions) s = .ok () t := rfl
  have after := modifyObj_self found write
  have plain : o.proxy = none := by simp [Obj.proxy, ordinary, ObjKind.proxy?]
  refine ⟨t, ?_, ?_, after, rfl, rfl, objAt_modify _ _ _⟩
  · rw [M.bind_apply, callFn_object_ordinary found ordinary]
    change integrityCall (.preventExtensions false) (.obj a) s = _
    simp only [integrityCall, M.bind_apply, getNonProxyObj, found, plain, Option.isSome_none,
      Bool.false_eq_true, ↓reduceIte, writeObj_of_region outside, write]
    rfl
  · change integrityCall (.isExtensible false) (.obj a) t = _
    have proxy : (o.withWrite Obj.preventExtensions).proxy = none := by
      rw [Obj.withWrite_proxy]
      exact plain
    simp only [integrityCall, M.bind_apply, getNonProxyObj, after, proxy, Option.isSome_none,
      Bool.false_eq_true, ↓reduceIte, Obj.withWrite_extensible]
    rfl

/-- Construction still sends the actual new target and all arguments to
the world even when the first argument qualifies for ordinary identity. -/
theorem constructTarget_object (n : Nat) (target : Val) (args : List Val) :
    constructTarget (W := W) (n + 1) target (.host IntrinsicName.object) args =
      (do
        let receiver ← toW target
        let argv ← args.mapM toW
        hostConstructed IntrinsicName.object
          (← converse n hostCode [] (.host IntrinsicName.object receiver argv true))) := by
  have original : hostNewTarget W.errorRealm IntrinsicName.object target = target := by
    cases W.errorRealm <;> rfl
  change hostNew (converse n) IntrinsicName.object target args = _
  rw [hostNew, original]

/-- A default derived constructor reaches the same Object construction
path through its current heap parent. Keep the original new target,
including when it is a further subclass. -/
theorem constructTarget_derived_object {s : State W} {child parent : Addr} {c p : Obj}
    (classAt : s.objAt child = some c) (plain : c.proxy = none) (derived : c.code = some .derived)
    (link : c.proto = some parent) (baseAt : s.objAt parent = some p) (direct : p.proxy = none)
    (base : p.code = some (.host IntrinsicName.object)) (n : Nat) (target : Val) (args : List Val) :
    constructTarget (n + 2) target (.obj child) args s =
      constructTarget (n + 1) target (.host IntrinsicName.object) args s := by
  have capable : isConstructor (.obj parent) s = .ok true s := by
    simp only [isConstructor, M.bind_apply, getNonProxyObj, baseAt, direct, Option.isSome_none,
      Bool.false_eq_true, ↓reduceIte, base]
    rfl
  simp only [constructTarget, M.bind_apply, getNonProxyObj, classAt, plain, derived,
    Option.isSome_none, Bool.false_eq_true, ↓reduceIte, link, constructParent, capable, baseAt, direct, base]
  rfl

/-- This concerns the resolved intrinsic, independently of a later read of
the writable property. Conversion preserves the full post-argument state,
and equality against any catalogued identity uses the exact handle. -/
theorem object_defineProperty (s : State W) (n : Nat) (this : Val) (rest : List Val) :
    typeOf s (.host Object.definePropertyHandle) = .ok "function" ∧
    (∀ other, (intrinsicType? other).isSome = true →
      strictEq (.host Object.definePropertyHandle) (.host other) W.hostObject =
        .ok (Object.definePropertyHandle == other)) ∧
    callFn (n + 1) (.host IntrinsicName.object) this (.host Object.definePropertyHandle :: rest) s =
      .ok (.host Object.definePropertyHandle) s := by
  have known : intrinsicType? Object.definePropertyHandle = some .function := rfl
  refine ⟨rfl, ?_, ?_⟩
  · intro other classified
    simp [strictEq, known, classified]
    rfl
  · rw [callFn_object]
    simp [objectIdentityEligible, knownHostFunction, known]

/-- An explicitly identified host constructor is already an object.
All argument evaluation precedes this call, which leaves the state intact. -/
theorem callFn_object_observedConstructor (s : State W) (n : Nat) (this : Val) (rest : List Val)
    {name : String} {host : HostObjectIdentity}
    (found : W.hostObject name = some host) (original : host.identity = name)
    (ordinary : host.htmlDda = false) (measured : host.observedConstructor = true) :
    callFn (n + 1) (.host IntrinsicName.object) this (.host name :: rest) s = .ok (.host name) s := by
  rw [callFn_object]
  simp [objectIdentityEligible, knownHostFunction, found, original, ordinary, measured]

/-- Even a world that reports "function" for an unclassified handle must
still answer the Object call. Keep the receiver and all evaluated arguments. -/
theorem callFn_object_unclassified (s : State W) (n : Nat) (this : Val) (rest : List Val)
    {name : String} (unknown : knownHostFunction W name = false) :
    callFn (n + 1) (.host IntrinsicName.object) this (.host name :: rest) s =
      (do
        let receiver ← toW this
        let argv ← (Val.host name :: rest).mapM toW
        converse n hostCode [] (.host IntrinsicName.object receiver argv false)) s := by
  rw [callFn_object]
  simp [objectIdentityEligible, unknown]

/-- The exact original method checks the current descriptor, even an
accessor, without calling it or handing any alias to the host. -/
private theorem callFn_slotOwnTag {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (plain : o.proxy = none)
    (slots : o.supportsObjectTag = true) (n : Nat) :
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.obj a, .symbol (.wellKnown .toStringTag)] s =
      .ok (.bool (o.props.lookup (.symbol (.wellKnown .toStringTag))).isSome) s := by
  let receiver := Val.host IntrinsicName.objectHasOwnProperty
  let args := [Val.obj a, .symbol (.wellKnown .toStringTag)]
  have answer : hostAnswers s IntrinsicName.functionCall receiver args = true := by
    simp [hostAnswers, receiver, args, collectionOwnTagCall]
  change hostInvoke (fun run => run) (converse n) IntrinsicName.functionCall receiver args s = _
  have localCall : CollectionCall.local? IntrinsicName.functionCall receiver args = none := rfl
  simp only [hostInvoke, localCall, M.bind_apply, getState, answer,
    show IntrinsicName.resumesGenerator IntrinsicName.functionCall = false from rfl, Bool.and_false,
    show (IntrinsicName.functionCall == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (IntrinsicName.functionCall == Object.hasOwnHandle) = false from rfl, Bool.false_eq_true, ↓reduceIte]
  change collectionOwnTag (.obj a) s = _
  have read : getNonProxyObj a s = .ok o s := by simp [getNonProxyObj, found, plain]
  simp only [collectionOwnTag, M.bind_apply, read, slots, ↓reduceIte]
  rfl

theorem callFn_collectionOwnTag {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (plain : o.proxy = none)
    (slots : (o.mapData.isSome || o.setData.isSome || o.weakSetData.isSome) = true) (n : Nat) :
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.obj a, .symbol (.wellKnown .toStringTag)] s =
      .ok (.bool (o.props.lookup (.symbol (.wellKnown .toStringTag))).isSome) s :=
  callFn_slotOwnTag found plain (by simp only [Obj.supportsObjectTag, slots, Bool.true_or]) n

/-- Even after a change of prototype, conversion returns the same WeakMap
and the original ownership method inspects only the current own keys. -/
theorem callFn_weakMapOwnTag {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (brand : o.kind = .weakMap)
    (noPromise : o.promise = none) (n : Nat) :
    callFn (n + 1) (.host IntrinsicName.object) .undef [.obj a] s = .ok (.obj a) s ∧
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.obj a, .symbol (.wellKnown .toStringTag)] s =
      .ok (.bool (o.props.lookup (.symbol (.wellKnown .toStringTag))).isSome) s := by
  constructor
  · rw [callFn_object]
    simp [objectIdentityEligible, found, brand, noPromise, Obj.proxy, ObjKind.proxy?]
  · exact callFn_slotOwnTag found (by simp [Obj.proxy, brand, ObjKind.proxy?])
      (by simp [Obj.supportsObjectTag, brand]) n

/-- A Promise slot authorizes the lookup, not a fixed own-property answer. -/
theorem callFn_promiseOwnTag {s : State W} {a : Addr} {o : Obj} {slot : PromiseSlot}
    (found : s.objAt a = some o) (ordinary : o.kind = .ordinary)
    (noCode : o.code = none) (live : o.promise = some slot) (n : Nat) :
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.obj a, .symbol (.wellKnown .toStringTag)] s =
      .ok (.bool (o.props.lookup (.symbol (.wellKnown .toStringTag))).isSome) s :=
  callFn_slotOwnTag found (by simp [Obj.proxy, ordinary, ObjKind.proxy?])
    (by simp [Obj.supportsObjectTag, ordinary, noCode, live]) n

/-- Presence and strict rejection use the actual lookup in the state
of the operation. An override with a writable descriptor or a setter
cannot satisfy this premise. Neither operation changes the state. -/
theorem collectionTag_readOnly {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (plain : o.proxy = none) (noView : o.integerView = none)
    (tag : JSString) (call : Call W) (v : Val)
    (live : lookupProp a (.symbol (.wellKnown .toStringTag)) s =
      .ok (some (.data (.str tag) false false true)) s) :
    hasProp (.symbol (.wellKnown .toStringTag)) (.obj a) s = .ok (.bool true) s ∧
    setProp call (.obj a) (.symbol (.wellKnown .toStringTag)) v s =
      .throw (.error .type s!"cannot assign to read only property {PropertyKey.symbol (.wellKnown .toStringTag)}") s := by
  let k := PropertyKey.symbol (.wellKnown .toStringTag)
  have key : toKey (.symbol (.wellKnown .toStringTag)) s = .ok k s := rfl
  change lookupProp a k s = _ at live
  constructor
  · simp only [hasProp, M.bind_apply, key, live]
    rfl
  have read : getNonProxyObj a s = .ok o s := by simp [getNonProxyObj, found, plain]
  have receiver : inspectProxy (.obj a) s = .ok none s := by
    simp [inspectProxy, State.proxyOf, found, plain]
  have path : inspectProxyLookup a k s = .ok none s := by
    cases h : proxyLookup s a k with
    | none => simp [inspectProxyLookup, h]
    | some proxy => simp [lookupProp, h, unknown] at live
  simp only [setProp, M.bind_apply, key, receiver, read, noView, setFromWith]
  rw [setFromWithFuel.eq_1, setFromWithOutcomeFuel.eq_1]
  simp only [M.bind_apply, path, receiver, ordinarySetOutcome, live]
  rfl

/-- With the inherited Promise descriptor still in place, strict
assignment preserves the post-RHS state, including the settlement and
registered reactions. Presence does not imply an own property. -/
theorem promiseTag_readOnly {s : State W} {a : Addr} {o : Obj} {slot : PromiseSlot}
    (found : s.objAt a = some o) (ordinary : o.kind = .ordinary)
    (noCode : o.code = none) (live : o.promise = some slot) (n : Nat) (v : Val)
    (inherited : o.props.lookup (.symbol (.wellKnown .toStringTag)) = none)
    (descriptor : lookupProp a (.symbol (.wellKnown .toStringTag)) s =
      .ok (some (.data (.str "Promise") false false true)) s) :
    hasProp (.symbol (.wellKnown .toStringTag)) (.obj a) s = .ok (.bool true) s ∧
    setProp (callFn n) (.obj a) (.symbol (.wellKnown .toStringTag)) v s =
      .throw (.error .type s!"cannot assign to read only property {PropertyKey.symbol (.wellKnown .toStringTag)}") s ∧
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.obj a, .symbol (.wellKnown .toStringTag)] s = .ok (.bool false) s := by
  obtain ⟨present, rejected⟩ := collectionTag_readOnly found
    (by simp [Obj.proxy, ordinary, ObjKind.proxy?])
    (by simp [Obj.integerView, ordinary, ObjKind.integerView?]) "Promise" (callFn n) v descriptor
  exact ⟨present, rejected, by simpa [inherited] using callFn_promiseOwnTag found ordinary noCode live n⟩

end CoreJS

end

module

public import EsmSplit.CoreJS.Eval
public import EsmSplit.CoreJS.WeakMapTag

public section

namespace CoreJS

variable {W : World}

/-- Eligibility supplies both the original callable's builtin tag and a
side-effect-free read with the actual receiver. In particular an inherited
getter returning undefined cannot be justified by its result alone. -/
theorem callableToStringEligible_read {s : State W} {this : Val} {args : List Val}
    (eligible : callableToStringEligible s this args = true) (call : Call W) :
    ∃ name, this = .host name ∧ args = [] ∧
    (∃ host, W.hostObject name = some host ∧ host.identity = name ∧ host.htmlDda = false ∧
      host.ownFunctionTag = some false ∧ host.builtinFunctionTag = true) ∧
    functionTag? s name = some false ∧
    getFrom call functionProto this (.symbol (.wellKnown .toStringTag)) s = .ok .undef s := by
  unfold callableToStringEligible at eligible
  split at eligible
  · rename_i name
    obtain ⟨measured, absent⟩ := Bool.and_eq_true_iff.mp eligible
    have missing := beq_iff_eq.mp absent
    have evidence := functionTag?_evidence missing
    have read := evidence.absent_getFrom call
    obtain ⟨host, own, _, _, found, original, ordinary, _, observed, _, _, _, _, _, _, absent⟩ := evidence
    have inherited := observed.trans (congrArg some (absent.mp rfl).1)
    exact ⟨name, rfl, rfl, ⟨host, found, original, ordinary, inherited, by simpa [found] using measured⟩,
      missing, read⟩
  · contradiction

/-- The constructor case still requires WeakMap's own observation. -/
theorem weakMapToStringEligible_read {s : State W} {args : List Val}
    (eligible : callableToStringEligible s (.host CollectionKind.weakMap.identity) args = true) (call : Call W) :
    args = [] ∧
    (∃ host, W.hostObject CollectionKind.weakMap.identity = some host ∧
      host.identity = CollectionKind.weakMap.identity ∧ host.htmlDda = false ∧
      host.ownFunctionTag = some false ∧ host.builtinFunctionTag = true) ∧
    weakMapTag? s CollectionKind.weakMap.identity = some false ∧
    getFrom call functionProto (.host CollectionKind.weakMap.identity) (.symbol (.wellKnown .toStringTag)) s =
      .ok .undef s := by
  obtain ⟨name, same, empty, measured, missing, read⟩ := callableToStringEligible_read eligible call
  cases same
  exact ⟨empty, measured, by simpa [weakMapTag?] using missing, read⟩

theorem hostAnswers_objectToString (s : State W) (this : Val) (args : List Val) :
    hostAnswers s Object.prototypeToStringHandle this args = callableToStringEligible s this args := by
  have untyped : Object.prototypeToStringHandle.startsWith "get TypedArray.prototype." = false :=
    String.startsWith_string_eq_false_iff.mpr (by decide)
  have skipped : regexpWordReplaceEligible s Object.prototypeToStringHandle this args = false := by
    unfold regexpWordReplaceEligible
    split <;> rfl
  unfold hostAnswers
  rw [untyped, skipped]
  cases callableToStringEligible s this args <;> rfl

/-- The evaluator reads the live tag on a branded arguments object or collection.
Otherwise it retains the guarded callable case and the complete fallback
conversation, including the original receiver and evaluated arguments. -/
theorem callFn_objectToString (s : State W) (n : Nat) (this : Val) (args : List Val) :
    callFn (n + 1) (.host Object.prototypeToStringHandle) this args s =
      match strictArgumentsReceiver s this with
      | some a => (getFrom (callFn n) a this (.symbol (.wellKnown .toStringTag)) >>= argumentsTagResult) s
      | none =>
        withCollectionTag (callFn n) this (fun t =>
          if callableToStringEligible t this args then .ok (.str "[object Function]") t
          else (do
            let receiver ← toW this
            let argv ← args.mapM toW
            converse n hostCode [] (.host Object.prototypeToStringHandle receiver argv false)) t) s := by
  change (match strictArgumentsReceiver s this with
    | some a => getFrom (callFn n) a this (.symbol (.wellKnown .toStringTag)) >>= argumentsTagResult
    | none => withCollectionTag (callFn n) this
        (hostInvoke (fun run => run) (converse n) Object.prototypeToStringHandle this args)) s = _
  cases strictArgumentsReceiver s this
  case some => rfl
  apply congrArg (fun fallback => withCollectionTag (callFn n) this fallback s)
  funext s
  have other : CollectionCall.local? Object.prototypeToStringHandle this args = none := by cases this <;> rfl
  change hostInvoke (fun run => run) (converse n) Object.prototypeToStringHandle this args s = _
  simp only [hostInvoke, other, M.bind_apply, getState, hostAnswers_objectToString,
    show IntrinsicName.resumesGenerator Object.prototypeToStringHandle = false from rfl, Bool.and_false,
    show (Object.prototypeToStringHandle == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (Object.prototypeToStringHandle == Object.hasOwnHandle) = false from rfl,
    Bool.false_eq_true, ↓reduceIte]
  change (if callableToStringEligible s this args then callableToString this args else _) s = _
  cases h : callableToStringEligible s this args <;>
    simp only [Bool.false_eq_true, ↓reduceIte, callableToString, h, M.bind_apply]

theorem withCollectionTag_obj (s : State W) (a : Addr) (call : Call W) (fallback : M W Val) :
    withCollectionTag call (.obj a) fallback s =
      (if collectionReceiver s a then
        getOrdinaryFromWith (fun x => x) call a (.obj a) (.symbol (.wellKnown .toStringTag)) >>=
          collectionTagResult
       else fallback) s := rfl

/-- Exact reduction to one live Get. A getter's receiver, effects and
exceptions are preserved; no name is inferred from the slots. -/
theorem callFn_collectionTag {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (plain : o.strictArguments = false)
    (slots : (o.mapData.isSome || o.setData.isSome || o.weakSetData.isSome) = true)
    (n : Nat) (args : List Val) :
    callFn (n + 1) (.host Object.prototypeToStringHandle) (.obj a) args s =
      (getOrdinaryFromWith (fun x => x) (callFn n) a (.obj a) (.symbol (.wellKnown .toStringTag)) >>=
        collectionTagResult) s := by
  rw [callFn_objectToString]
  have skip : strictArgumentsReceiver s (.obj a) = none := by
    simp [strictArgumentsReceiver, found, plain]
  have hit : collectionReceiver s a = true := by
    simp only [collectionReceiver, found, Option.any, Obj.supportsObjectTag, slots, Bool.true_or]
  simp only [skip]
  erw [withCollectionTag_obj s a (callFn n)]
  erw [ite_eq_left hit]

/-- The WeakMap marker selects ordinary Get, never a fixed tag string.
Changing or removing the prototype affects this very lookup. -/
theorem callFn_weakMapInstanceTag {s : State W} {a : Addr} {o : Obj}
    (found : s.objAt a = some o) (brand : o.kind = .weakMap) (n : Nat) (args : List Val) :
    callFn (n + 1) (.host Object.prototypeToStringHandle) (.obj a) args s =
      (getOrdinaryFromWith (fun x => x) (callFn n) a (.obj a) (.symbol (.wellKnown .toStringTag)) >>=
        collectionTagResult) s := by
  rw [callFn_objectToString]
  have skip : strictArgumentsReceiver s (.obj a) = none := by
    simp [strictArgumentsReceiver, found, Obj.strictArguments, brand]
  have hit : collectionReceiver s a = true := by
    simp [collectionReceiver, found, Obj.supportsObjectTag, brand]
  simp only [skip]
  erw [withCollectionTag_obj s a (callFn n), ite_eq_left hit]

/-- All three Promise states use Get on the live chain. Deletion, a getter
or a non-string override can change the result without changing the slot. -/
theorem callFn_promiseTag {s : State W} {a : Addr} {o : Obj} {slot : PromiseSlot}
    (found : s.objAt a = some o) (ordinary : o.kind = .ordinary)
    (noCode : o.code = none) (live : o.promise = some slot) (n : Nat) (args : List Val) :
    callFn (n + 1) (.host Object.prototypeToStringHandle) (.obj a) args s =
      (getOrdinaryFromWith (fun x => x) (callFn n) a (.obj a) (.symbol (.wellKnown .toStringTag)) >>=
        collectionTagResult) s := by
  rw [callFn_objectToString]
  have skip : strictArgumentsReceiver s (.obj a) = none := by
    simp [strictArgumentsReceiver, found, Obj.strictArguments, ordinary]
  have hit : collectionReceiver s a = true := by
    simp [collectionReceiver, found, Obj.supportsObjectTag, ordinary, noCode, live]
  simp only [skip]
  erw [withCollectionTag_obj s a (callFn n), ite_eq_left hit]

end CoreJS

end

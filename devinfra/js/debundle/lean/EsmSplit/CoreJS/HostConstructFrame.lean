module

public import EsmSplit.CoreJS.CallDispatchFrame

@[expose] public section

namespace CoreJS

variable {W : World}

private theorem reachFrame_constructRegExp {r R cells A} (regexpRoot : A (.obj regexpProto))
    (allocate : ∀ o : Obj, (∀ node ∈ o.nodes, A node) →
      ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr)) (args : List Val) :
    ReachFrame G r R cells A (SafeVal A) (constructRegExp args : M W Val) := by
  unfold constructRegExp
  split <;> try exact reachFrame_unknown r R cells A _ _
  apply (allocate _ ?_).bind
  · exact fun a ha => reachFrame_pure r R cells A (Val.obj a) (safeVal_obj.2 ha)
  · simpa [regexpObject, Obj.nodes, Property.nodes, Val.nodes] using regexpRoot

private theorem reachFrame_guardCollectionInput {r R cells A α} (away : Away r R A)
    {P : α → Prop}
    {kind method iterable} (root : A (.obj (collectionProto kind))) {empty : α} {read : M W α}
    (emptySafe : P empty) (framed : ReachFrame G r R cells A P read) :
    ReachFrame G r R cells A P (guardCollectionInput kind method iterable empty read) := by
  unfold guardCollectionInput
  split
  · exact reachFrame_pure r R cells A _ emptySafe
  · apply (reachFrame_getNonProxyObj away root).bind
    intro prototype _
    split <;> dsimp only <;> try exact reachFrame_unknown r R cells A _ _
    split <;> first | exact framed | exact reachFrame_unknown r R cells A _ _

private theorem reachFrame_constructPrimitiveSet {r R cells A} (away : Away r R A)
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (setRoot : A (.obj (collectionProto .set))) (iteratorRoot : A (.obj arrayIteratorProto))
    (allocate : ∀ o : Obj, (∀ node ∈ o.nodes, A node) →
      ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    (iterable : Val) (safe : SafeVal A iterable) :
    ReachFrame G r R cells A (SafeVal A) (constructPrimitiveSet iterable : M W Val) := by
  unfold constructPrimitiveSet
  refine ReachFrame.bind (P := fun _ => True) ?_ fun entries _ => ?_
  · apply reachFrame_guardCollectionInput away setRoot trivial
    refine ReachFrame.bind (P := fun _ => True) ?_ fun _ _ => reachFrame_pure r R cells A _ trivial
    unfold primitiveSetInput
    split
    · unfold readStringIterator
      refine ReachFrame.bind (P := fun _ => True) ?_ fun _ _ => reachFrame_pure r R cells A _ trivial
      apply (reachFrame_checkOwnDataMethod away (intrinsic _) _ _ _).bind
      intro _ _
      apply (reachFrame_checkOwnDataMethod away (intrinsic _) _ _ _).bind
      exact fun _ _ => reachFrame_pure r R cells A _ trivial
    · exact reachFrame_readDenseArray away iteratorRoot _ _ _ iterable safe
  · refine (allocate _ ?_).bind ?_
    · intro node mem
      simp [collectionObject, Obj.nodes, List.mem_flatMap, Obj.setData, Obj.mapData, Obj.mapValueCursor, Obj.proxy] at mem
      rcases mem with rfl | ⟨_, hmem, edge⟩
      · exact setRoot
      · obtain ⟨p, _, rfl⟩ := hmem
        cases p <;> cases edge
    intro address found
    exact reachFrame_pure r R cells A _ (safeVal_obj.2 found)

private theorem reachFrame_readMapEntryProperty {r R cells A} (away : Away r R A)
    {address : Addr} (addressSafe : A (.obj address)) (key : String) :
    ReachFrame G r R cells A (SafeVal A) (readMapEntryProperty address key : M W Val) := by
  unfold readMapEntryProperty
  apply (reachFrame_lookupProp away addressSafe (.str key)).bind
  intro result accessible
  cases result with
  | none =>
    change ReachFrame G r R cells A (SafeVal A) (pure Val.undef)
    exact reachFrame_pure r R cells A Val.undef (by simp [SafeVal, Val.nodes])
  | some property =>
    have safeProperty := accessible property rfl
    cases property with
    | data value _ _ _ =>
      change ReachFrame G r R cells A (SafeVal A) (pure value)
      apply reachFrame_pure
      intro node member
      exact safeProperty node (by simpa [Property.nodes] using member)
    | accessor getter setter enumerable configurable =>
      change ReachFrame G r R cells A (SafeVal A)
        (unknown "Map entry Get requires an effectful accessor call")
      exact reachFrame_unknown r R cells A _ _
    | unobserved => exact reachFrame_unknown r R cells A _ _
    | named name writable enumerable configurable =>
      change ReachFrame G r R cells A (SafeVal A) (unknown "Map entry Get reaches a named binding")
      exact reachFrame_unknown r R cells A _ _

theorem reachFrame_readMapPair {r R cells A} (away : Away r R A)
    (entry : Val) (safe : SafeVal A entry) :
    ReachFrame G r R cells A (SafeMapEntry A)
      (readMapPair entry : M W (SetKey × Val)) := by
  cases entry with
  | obj address =>
    have addressSafe := (safeVal_obj).1 safe
    simp [readMapPair]
    apply (reachFrame_readMapEntryProperty away addressSafe "0").bind
    intro key keySafe
    apply (reachFrame_readMapEntryProperty away addressSafe "1").bind
    intro value valueSafe
    split
    · rename_i represented hk
      exact reachFrame_pure r R cells A _ ⟨setKey_safe keySafe hk, valueSafe⟩
    · exact reachFrame_unknown r R cells A _ _
  | host name =>
    unfold readMapPair
    exact reachFrame_unknown r R cells A _ _
  | error kind message =>
    unfold readMapPair
    exact reachFrame_unknown r R cells A _ _
  | undef | null | bool _ | bigint _ | num _ | str _ | symbol _ =>
    unfold readMapPair
    exact reachFrame_unknown r R cells A _ _

theorem mapEntries_fold_safe {A : HeapNode → Prop} (entries accumulated : List (SetKey × Val))
    (entrySafe : ∀ entry ∈ entries, SafeMapEntry A entry)
    (accumulatedSafe : ∀ entry ∈ accumulated, SafeMapEntry A entry) :
    ∀ entry ∈ entries.foldl (fun map (key, value) => insertMapEntry key value map) accumulated,
      SafeMapEntry A entry := by
  induction entries generalizing accumulated with
  | nil => exact accumulatedSafe
  | cons pair rest ih =>
    rcases pair with ⟨key, value⟩
    exact ih _ (fun entry mem => entrySafe entry (List.mem_cons_of_mem _ mem))
      (insertMapEntry_safe key value (entrySafe (key, value) (by simp)).1
        (entrySafe (key, value) (by simp)).2 accumulated accumulatedSafe)

theorem reachFrame_constructMap {r R cells A} (away : Away r R A)
    (mapRoot : A (.obj (collectionProto .map))) (iteratorRoot : A (.obj arrayIteratorProto))
    (allocate : ∀ o : Obj, (∀ node ∈ o.nodes, A node) →
      ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    (iterable : Val) (safe : SafeVal A iterable) :
    ReachFrame G r R cells A (SafeVal A) (constructMap iterable : M W Val) := by
  unfold constructMap mapEntries
  refine ReachFrame.bind (P := fun entries => ∀ entry ∈ entries, SafeMapEntry A entry) ?_ fun entries hs => ?_
  · apply reachFrame_guardCollectionInput away mapRoot
    · simp
    · exact (reachFrame_readDenseArrayWith_result away iteratorRoot _ _ _
        (reachFrame_readMapPair away) iterable safe).bind fun pairs accessible =>
      reachFrame_pure r R cells A _ (mapEntries_fold_safe pairs [] accessible (by simp))
  · refine (allocate _ ?_).bind ?_
    · intro node member
      simp [collectionObject, Obj.nodes, List.mem_flatMap, Obj.setData, Obj.mapData, Obj.mapValueCursor, Obj.proxy] at member
      rcases member with rfl | ⟨key, value, mem, edge⟩
      · exact mapRoot
      · rcases edge with keyEdge | valueEdge
        · exact (hs (key, value) mem).1 node keyEdge
        · exact (hs (key, value) mem).2 node valueEdge
    intro address found
    exact reachFrame_pure r R cells A _ (safeVal_obj.2 found)

private theorem reachFrame_constructWeakSet {r R cells A} (away : Away r R A)
    (root : A (.obj (collectionProto .weakSet))) (iteratorRoot : A (.obj arrayIteratorProto))
    (allocate : ∀ o : Obj, (∀ node ∈ o.nodes, A node) →
      ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    (iterable : Val) (safe : SafeVal A iterable) :
    ReachFrame G r R cells A (SafeVal A) (constructWeakSet iterable : M W Val) := by
  unfold constructWeakSet weakSetKeys
  refine ReachFrame.bind (P := fun _ => True) ?_ fun _ _ => ?_
  · apply reachFrame_guardCollectionInput away root trivial
    exact reachFrame_readDenseArray away iteratorRoot _ _ _ iterable safe
  · refine (allocate _ ?_).bind ?_
    · change ∀ node ∈ [HeapNode.obj (collectionProto .weakSet)], A node
      simpa using root
    intro address found
    exact reachFrame_pure r R cells A _ (safeVal_obj.2 found)

private theorem reachFrame_constructEmptyWeakMap {r R cells A} (away : Away r R A)
    (root : A (.obj (collectionProto .weakMap))) (iteratorRoot : A (.obj arrayIteratorProto))
    (allocate : ∀ o : Obj, (∀ node ∈ o.nodes, A node) →
      ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    (iterable : Val) (safe : SafeVal A iterable) :
    ReachFrame G r R cells A (SafeVal A) (constructEmptyWeakMap iterable : M W Val) := by
  unfold constructEmptyWeakMap
  refine ReachFrame.bind (P := fun _ => True) ?_ fun _ _ => ?_
  · apply reachFrame_guardCollectionInput away root trivial
    exact (reachFrame_readDenseArray away iteratorRoot _ _ _ iterable safe).bind fun _ _ =>
      reachFrame_pure r R cells A _ trivial
  · refine (allocate _ ?_).bind ?_
    · change ∀ node ∈ [HeapNode.obj (collectionProto .weakMap)], A node
      simpa using root
    intro address found
    exact reachFrame_pure r R cells A _ (safeVal_obj.2 found)

private theorem reachFrame_checkProxyHandler {r R cells A} (away : Away r R A) {handler : Addr}
    (hh : A (.obj handler)) :
    ReachFrame G r R cells A (fun _ => True) (checkProxyHandler handler : M W Unit) := by
  constructor
  · intro s H C _ _
    have excluded : handler.region ≠ r := away.region _ hh
    simp only [checkProxyHandler, State.objAt_put, ite_eq_right excluded]
    cases s.objAt handler <;> rfl
  · intro s _ _
    unfold checkProxyHandler
    cases s.objAt handler <;> exact Preserves.refl r R s
  · intro s hs _
    unfold checkProxyHandler
    cases s.objAt handler with
    | none => exact hs
    | some _ => exact ⟨trivial, hs⟩

private theorem reachFrame_proxyTargetCallable {r R cells A} (away : Away r R A) {target : Addr}
    (ht : A (.obj target)) :
    ReachFrame G r R cells A (fun _ => True) (proxyTargetCallable target : M W Bool) := by
  unfold proxyTargetCallable
  apply (reachFrame_proxyOf away (.obj target) (safeVal_obj.2 ht)).bind
  intro slot hs
  cases slot with
  | none =>
    apply (reachFrame_getNonProxyObj away ht).bind
    exact fun _ _ => reachFrame_pure r R cells A _ trivial
  | some inner =>
    dsimp only
    split
    · exact reachFrame_unknown r R cells A _ _
    apply (reachFrame_getNonProxyObj away (hs inner rfl).1).bind
    exact fun _ _ => reachFrame_pure r R cells A _ trivial

private theorem reachFrame_constructProxy {r R cells A} (away : Away r R A)
    (allocate : ∀ o : Obj, (∀ node ∈ o.nodes, A node) →
      ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    (args : List Val) (safe : ∀ v ∈ args, SafeVal A v) :
    ReachFrame G r R cells A (SafeVal A) (constructProxy args : M W Val) := by
  unfold constructProxy
  split
  · rename_i target handler targetEq handlerEq
    have arg (i : Nat) : SafeVal A (args[i]?.getD .undef) := by
      cases h : args[i]? with
      | none => exact fun _ hn => by cases hn
      | some x => exact safe x (List.mem_of_getElem? h)
    have head : SafeVal A (args.headD .undef) := by
      cases args with
      | nil => exact fun _ hn => by cases hn
      | cons value rest => exact safe value (by simp)
    have ht : A (.obj target) := safeVal_obj.1 (targetEq ▸ head)
    have hh : A (.obj handler) := safeVal_obj.1 (handlerEq ▸ arg 1)
    apply (reachFrame_proxyTargetCallable away ht).bind
    intro callable _
    apply (reachFrame_checkProxyHandler away hh).bind
    intro _ _
    apply (allocate (proxyObject target handler callable) ?_).bind
    · intro addr h
      exact reachFrame_pure r R cells A (Val.obj addr) (safeVal_obj.2 h)
    · intro node h
      simp [proxyObject, Obj.nodes, ProxySlots.nodes, Obj.setData, Obj.mapData, Obj.mapValueCursor, Obj.proxy] at h
      rcases h with rfl | rfl
      · exact ht
      · exact hh
  all_goals first | exact reachFrame_unknown r R cells A _ _ | exact reachFrame_typeError _

/-- A modeled host construct preserves reachability through its prototype and stored contents. -/
theorem reachFrame_constructHost {r R cells A} (away : Away r R A)
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (errors : NativeErrorsFramed W G r R cells A)
    (collectionRoot : ∀ k, A (.obj (collectionProto k))) (iteratorRoot : A (.obj arrayIteratorProto))
    (arrayRoot : A (.obj arrayProto)) (regexpRoot : A (.obj regexpProto))
    (allocate :
      ∀ o : Obj,
        (∀ node ∈ o.nodes, A node) →
          ReachFrame G r R cells A (fun a => A (.obj a)) (alloc o : M W Addr))
    {other : M W Val} (hother : ReachFrame G r R cells A (SafeVal A) other)
    (name : String) (target : Val) (args : List Val)
    (safeArgs : ∀ v ∈ args, SafeVal A v) :
    ReachFrame G r R cells A (SafeVal A) (constructHost other name target args : M W Val) := by
  unfold constructHost
  split
  · exact reachFrame_constructArray arrayRoot errors allocate args safeArgs
  split
  · exact reachFrame_constructRegExp regexpRoot allocate args
  split
  · exact reachFrame_constructProxy away allocate args safeArgs
  split
  · split
    · refine (allocate _ fun node h => ?_).bind fun a ha =>
        reachFrame_pure r R cells A (Val.obj a) (safeVal_obj.2 ha)
      simp only [collectionObject, Obj.nodes, Obj.internalNodes, Option.toList_some, List.map_cons, List.map_nil,
        List.flatMap_nil, Option.toList_none, List.append_nil] at h
      rename_i k _ _ _ _ _ _
      cases k <;> simp [Obj.setData, Obj.mapData, Obj.mapValueCursor, Obj.proxy] at h <;> subst node <;> exact collectionRoot _
    · exact hother
  · split
    · exact reachFrame_constructPrimitiveSet away intrinsic (collectionRoot .set) iteratorRoot allocate _
        (safeArgs _ (by simp))
    · exact hother
  · split
    · exact reachFrame_constructMap away (collectionRoot .map) iteratorRoot allocate _
        (safeArgs _ (by simp))
    · exact hother
  · split
    · exact reachFrame_constructWeakSet away (collectionRoot .weakSet) iteratorRoot allocate _
        (safeArgs _ (by simp))
    · exact hother
  · split
    · exact reachFrame_constructEmptyWeakMap away (collectionRoot .weakMap) iteratorRoot allocate _
        (safeArgs _ (by simp))
    · exact hother
  · exact hother

end CoreJS

end

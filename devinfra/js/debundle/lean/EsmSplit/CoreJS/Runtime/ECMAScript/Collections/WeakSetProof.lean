module

public import EsmSplit.CoreJS.ClassOrigin
public import EsmSplit.CoreJS.StateMatch

public section

namespace CoreJS

variable {W : World}

/-- Only the intrinsic new target may take the guarded allocation path. -/
theorem weakSet_other_target (other : M W Val) (target : Val) (arg : Val) (rest : List Val)
    (different : target ≠ .host "%WeakSet%") :
    constructHost other "%WeakSet%" target (arg :: rest) = other := by
  cases target <;> try rfl
  case host name =>
    have h : (name == "%WeakSet%") = false := by simpa using different
    change (if name == "%WeakSet%" then constructWeakSet arg else other) = other
    rw [h]
    rfl

/-- Once the intrinsic adder and iterator guards return their address
snapshot, the constructor allocates a fresh object. Membership through
the native method observes precisely that snapshot, without changing state. -/
theorem weakSet_construct_has (other : M W Val) (arg : Val) (rest : List Val)
    {s t u : State W} {keys : List Addr} {a : Addr}
    (snapshot : weakSetKeys arg s = .ok keys t)
    (made : constructHost other "%WeakSet%" (.host "%WeakSet%") (arg :: rest) s = .ok (.obj a) u) :
    t.objAt a = none ∧ Extends t u ∧
      ∀ key : Addr, CollectionCall.run .weakSetHas (.obj a) [.obj key] u =
        .ok (.bool (keys.contains key)) u := by
  change constructWeakSet arg s = .ok (.obj a) u at made
  unfold constructWeakSet at made
  rw [M.bind_apply, snapshot] at made
  change (alloc { collectionObject .weakSet with kind := .weakSet keys } >>=
    fun b => pure (Val.obj b)) t = .ok (.obj a) u at made
  obtain ⟨b, v, allocated, result⟩ := bind_ok made
  change Res.ok (Val.obj b) v = Res.ok (.obj a) u at result
  cases result
  refine ⟨(alloc_ok allocated).1, (alloc_ok allocated).2, ?_⟩
  intro key
  change weakSetHas (.obj _) (.obj key) _ = _
  simp only [weakSetHas, M.bind_apply, getNonProxyObj, alloc_objAt allocated]
  rfl

private theorem weakSet_present {s : State W} {a key : Addr} {o : Obj} {keys : List Addr}
    (found : s.objAt a = some o) (slot : o.kind = .weakSet keys) (member : key ∈ keys) :
    CollectionCall.run .weakSetAdd (.obj a) [.obj key] s = .ok (.obj a) s ∧
      ∀ query : Addr, CollectionCall.run .weakSetHas (.obj a) [.obj query] s =
        .ok (.bool (decide (query ∈ keys))) s := by
  have read : getNonProxyObj a s = .ok o s := by
    simp [getNonProxyObj, found, Obj.proxy, slot]
  have data : o.weakSetData = some keys := by simp [Obj.weakSetData, slot]
  constructor
  · change weakSetAdd (.obj a) (.obj key) s = _
    simp [weakSetAdd, M.bind_apply, read, data, member]
    rfl
  · intro query
    change weakSetHas (.obj a) (.obj query) s = _
    simp [weakSetHas, M.bind_apply, read, data]
    rfl

/-- A WeakSet allocated outside the host region accepts an object key.
The returned receiver observes precisely the union with that identity;
adding it again leaves the complete state unchanged. -/
theorem weakSet_add_has {s : State W} {a : Addr} {o : Obj} {keys : List Addr}
    (localSet : a.region ≠ 0) (found : s.objAt a = some o) (slot : o.kind = .weakSet keys)
    (key : Addr) :
    ∃ t, CollectionCall.run .weakSetAdd (.obj a) [.obj key] s = .ok (.obj a) t ∧
      CollectionCall.run .weakSetAdd (.obj a) [.obj key] t = .ok (.obj a) t ∧
      ∀ query : Addr, CollectionCall.run .weakSetHas (.obj a) [.obj query] t =
        .ok (.bool (decide (query ∈ keys ∨ query = key))) t := by
  by_cases member : key ∈ keys
  · obtain ⟨same, has⟩ := weakSet_present found slot member
    refine ⟨s, same, same, fun query => ?_⟩
    by_cases h : query = key
    · subst query; simpa [member] using has key
    · simpa [h] using has query
  let update := fun old : Obj => {old with kind := .weakSet (keys ++ [key])}
  let t := {s with heap := s.heap.modify a.region (·.modify a.index (Obj.withWrite update))}
  have wrote : modifyObj a (Obj.withWrite update) s = .ok () t := rfl
  have kind : (Obj.withWrite update o).kind = .weakSet (keys ++ [key]) := by
    rw [Obj.withWrite_kind]
  obtain ⟨same, has⟩ := weakSet_present (key := key) (modifyObj_self found wrote) kind (by simp)
  refine ⟨t, ?_, same, fun query => ?_⟩
  · have read : getNonProxyObj a s = .ok o s := by
      simp [getNonProxyObj, found, Obj.proxy, slot]
    have data : o.weakSetData = some keys := by simp [Obj.weakSetData, slot]
    change weakSetAdd (.obj a) (.obj key) s = _
    simp [weakSetAdd, M.bind_apply, read, data, member, writeObj_of_region localSet]
    rfl
  · simpa using has query

/-- A match cannot hide a difference in extensibility or in the private
membership snapshot, even when every visible property agrees. -/
theorem weakSet_match_rejects {a b : Obj}
    (different : a.extensible ≠ b.extensible ∨ a.weakSetData ≠ b.weakSetData) :
    StateMatch.objMatch a b = none := by
  cases StateMatch.objMatch a b with
  | none => rfl
  | some eq =>
    cases eq.down
    simp at different

/-- Changing integrity affects extensibility and descriptors, not the brand or keys. -/
theorem weakSet_integrity (o : Obj) :
    o.preventExtensions.weakSetData = o.weakSetData ∧
    o.seal.weakSetData = o.weakSetData ∧ o.freeze.weakSetData = o.weakSetData := by
  exact ⟨rfl, rfl, rfl⟩

end CoreJS

end

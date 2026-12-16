module

public import EsmSplit.CoreJS.MachineExtentIterator

public section

namespace CoreJS.Machine.Extent

variable {W : World} {α β : Type}

theorem mapList {f : α → M W β} (each : ∀ x, Extent (f x)) (xs : List α) :
    Extent (xs.mapM f) := by
  suffices ∀ acc, Extent (List.mapM.loop f xs acc) from this []
  induction xs with
  | nil => intro acc; exact pure _
  | cons x xs ih => exact fun acc => (each x).bind fun y => ih (y :: acc)

/-- The native iterator snapshot checks the iterator descriptors and
inherited holes. Its element reader may itself perform stateful work. -/
theorem denseArrayWith {read : Val → M W α} (each : ∀ v, Extent (read v))
    (bound : Nat) (why : String) (v : Val) : Extent (readDenseArrayWith read bound why v) := by
  unfold readDenseArrayWith
  repeat' first
    | with_reducible exact lookupDescriptor _ _
    | with_reducible exact nativeNext _
    | with_reducible refine mapList (fun _ => ?_) _
    | with_reducible exact each _
    | extent_step

private theorem denseArray (convert : Val → Option α) (bound : Nat) (why : String) (v : Val) :
    Extent (readDenseArray convert bound why v : M W (List α)) := by
  unfold readDenseArray
  refine denseArrayWith (fun _ => ?_) _ _ _
  repeat' extent_step

private theorem mapPair (entry : Val) : Extent (readMapPair entry : M W (SetKey × Val)) := by
  unfold readMapPair readMapEntryProperty
  repeat' first | with_reducible exact lookupDescriptor _ _ | extent_step

private theorem setInput (v : Val) : Extent (primitiveSetInput v : M W (List Primitive)) := by
  unfold primitiveSetInput readStringIterator checkOwnDataMethod
  repeat' first | with_reducible exact denseArray _ _ _ _ | extent_step

private theorem proxy (args : List Val) : Extent (constructProxy args : M W Val) := by
  have inspect (v : Val) : Extent (inspectProxy v : M W (Option ProxySlots)) := fun _ => ⟨rfl, rfl⟩
  have handler (a : Addr) : Extent (checkProxyHandler a : M W Unit) := by
    intro s
    unfold checkProxyHandler
    split <;> exact ⟨rfl, rfl⟩
  unfold constructProxy proxyTargetCallable
  repeat' first
    | with_reducible exact inspect _
    | with_reducible exact handler _
    | extent_step

/-- Intrinsic constructor dispatch only specializes matching new targets.
Other identities and derived targets may run an effectful fallback. -/
theorem constructHost {other : M W Val} (fallback : Extent other)
    (name : String) (target : Val) (args : List Val) :
    Extent (CoreJS.constructHost other name target args) := by
  unfold CoreJS.constructHost constructArray constructRegExp constructPrimitiveSet constructMap
    constructWeakSet constructEmptyWeakMap primitiveSetEntries mapEntries weakSetKeys
    checkEmptyWeakMapInput guardCollectionInput
  repeat' first
    | with_reducible exact fallback
    | with_reducible exact proxy _
    | with_reducible exact setInput _
    | with_reducible exact denseArray _ _ _ _
    | with_reducible exact denseArrayWith mapPair _ _ _
    | extent_step
    | dsimp only

end CoreJS.Machine.Extent

end

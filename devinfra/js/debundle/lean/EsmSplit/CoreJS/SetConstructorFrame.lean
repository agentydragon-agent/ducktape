module

public import EsmSplit.CoreJS.ConstructDispatch
public import EsmSplit.CoreJS.Frame

@[expose] public section

namespace CoreJS

private theorem inert_mapM {f : α → M w β} (hf : ∀ x, Inert (f x)) (xs : List α) :
    Inert (xs.mapM f) := by
  suffices ∀ acc, Inert (List.mapM.loop f xs acc) from this []
  induction xs with
  | nil => intro acc; exact inert_pure _
  | cons x xs ih =>
    intro acc
    exact inert_bind (hf x) (fun y => ih (y :: acc))

private theorem inert_checkOwnDataMethod (proto key expected why) :
    Inert (checkOwnDataMethod proto key expected why : M w _) := by
  unfold checkOwnDataMethod
  apply inert_bind (inert_getNonProxyObj _) fun _ => ?_
  split
  · split <;> first | exact inert_pure _ | exact inert_unknown _
  · exact inert_unknown _

private theorem inert_setEntries (input : Val) : Inert (primitiveSetEntries input : M w _) := by
  unfold primitiveSetEntries guardCollectionInput
  split
  · exact inert_pure _
  · apply inert_bind (inert_getNonProxyObj _) fun prototype => ?_
    split <;> dsimp only <;> try exact inert_unknown _
    split
    · apply inert_bind ?_ fun _ => inert_pure _
      unfold primitiveSetInput
      split
      · unfold readStringIterator
        exact inert_bind (inert_bind (inert_checkOwnDataMethod _ _ _ _) fun _ =>
          inert_bind (inert_checkOwnDataMethod _ _ _ _) fun _ => inert_pure _) fun _ => inert_pure _
      unfold readDenseArray readDenseArrayWith
      split <;> try exact inert_unknown _
      apply inert_bind (inert_lookupProp _ _) fun _ => ?_
      split <;> try exact inert_unknown _
      apply inert_bind ?_ fun _ => ?_
      · exact inert_checkOwnDataMethod _ _ _ _
      · apply inert_bind (inert_getNonProxyObj _) fun obj => ?_
        apply inert_bind (inert_lift _) fun indices => ?_
        apply inert_mapM
        intro index
        split
        · dsimp only
          split <;> first | exact inert_pure _ | exact inert_unknown _
        · apply inert_bind (inert_lookupProp _ _) fun _ => ?_
          split
          · dsimp only
            split <;> first | exact inert_pure _ | exact inert_unknown _
          · exact inert_unknown _
        · exact inert_unknown _
    · exact inert_unknown _

/-- Once the arguments are values, constructing the intrinsic Set with itself as
new target reads descriptors and allocates a fresh object. The frame is independent
of the caller's evaluator and of the hooks for user-defined constructors. -/
theorem dispatchIntrinsicSet_extends {w : World} {mid t : State w}
    {call : Call w} {construct : Val → Val → List Val → M w Val}
    {conversation : Nat → List (Option Addr) → Told → M w Val}
    {statements : Env → List Stmt → M w Flow} {arguments : Env → List Expr → M w (List Val)}
    {runFields : Env → Addr → List (PropertyKey × Expr) → M w Unit}
    {vs : List Val} (made : dispatchConstruct call construct conversation statements arguments runFields
      (.host "%Set%") (.host "%Set%") vs mid = .ok v t) : Extends mid t := by
  have allocated (o : Obj) (made : ((Val.obj <$> alloc o) : M w Val) mid = .ok v t) :
      Extends mid t := by
    obtain ⟨a, final, allocates, returns⟩ := bind_ok (m := alloc o) (f := fun a => pure (Val.obj a)) made
    cases returns
    exact (alloc_ok allocates).2
  cases vs with
  | nil => exact allocated (collectionObject .set) made
  | cons input rest =>
    change constructPrimitiveSet input mid = _ at made
    obtain ⟨entries, readState, read, allocates⟩ := bind_ok (m := primitiveSetEntries input)
      (f := fun entries => Val.obj <$> alloc { collectionObject .set with kind := .set (entries.map SetKey.prim) }) made
    rw [(inert_setEntries input).ok read] at allocates
    exact allocated _ allocates

end CoreJS

end

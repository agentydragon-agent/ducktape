module

public import EsmSplit.CoreJS.MachineExtent

public section

namespace CoreJS.Machine.Extent

variable {W : World} {call : Call W}

private theorem requireObject (why : String) (v : Val) :
    Extent (requireIteratorObject why v : M W Addr) := by
  unfold requireIteratorObject
  repeat' extent_step

theorem nativeNext (why : String) : Extent (checkArrayIteratorNext why : M W Unit) := by
  unfold checkArrayIteratorNext checkOwnDataMethod
  repeat' extent_step

theorem lookupDescriptor (a : Addr) (key : PropertyKey) :
    Extent (lookupProp a key : M W (Option Property)) := by
  intro s
  unfold lookupProp
  repeat' first | exact unchanged rfl rfl | split

variable (calls : ∀ f receiver args, Extent (call f receiver args))
  (get : ∀ base key, Extent (CoreJS.getProp call base key))

include calls get

/-- [GetIterator](https://tc39.es/ecma262/#sec-getiterator) for synchronous
iteration. Native array cursors check the installed next method. Other
iterators cache the result of an effectful property read. -/
theorem getIterator (value : Val) : Extent (CoreJS.getIterator call value) := by
  unfold CoreJS.getIterator
  refine bind (get _ _) ?_
  intro method
  split
  · refine bind ?_ fun _ => (nativeNext _).bind fun _ => pure _
    unfold arrayValuesSource
    repeat' extent_step
  · exact (calls _ _ _).bind fun v => (requireObject _ v).bind fun _ =>
      (get _ _).bind fun _ => pure _

/-- [IteratorStep](https://tc39.es/ecma262/#sec-iteratorstep) with an
optional [IteratorValue](https://tc39.es/ecma262/#sec-iteratorvalue).
Elision skips a user result's value getter, but native next reads the
live index even when the caller discards its value. -/
theorem iteratorStep (cursor : IteratorCursor) (readValue : Bool) :
    Extent (CoreJS.iteratorStep call cursor readValue) := by
  unfold CoreJS.iteratorStep
  repeat' first
    | with_reducible exact calls _ _ _
    | with_reducible exact get _ _
    | with_reducible exact requireObject _ _
    | extent_step

theorem callIteratorReturn (cursor : IteratorCursor) :
    Extent (CoreJS.callIteratorReturn call cursor) := by
  unfold CoreJS.callIteratorReturn
  repeat' first
    | with_reducible exact calls _ _ _
    | with_reducible exact get _ _
    | with_reducible exact lookupDescriptor _ _
    | extent_step

/-- [IteratorClose](https://tc39.es/ecma262/#sec-iteratorclose) attempts
return even on a throw. The state after that attempt matters even when
the original throw takes precedence. -/
theorem iteratorClose {α : Type} (cursor : IteratorCursor) (completion : Except Val α) :
    Extent (CoreJS.iteratorClose call cursor completion) := by
  unfold CoreJS.iteratorClose
  refine bind (callIteratorReturn calls get cursor).attempt ?_
  intro result
  repeat' extent_step

/-- [IteratorToList](https://tc39.es/ecma262/#sec-iteratortolist) for the
machine's bounded traversal, including exhausted fuel. -/
theorem collectIterator (fuel : Nat) (cursor : IteratorCursor) :
    Extent (CoreJS.collectIterator call fuel cursor) := by
  induction fuel generalizing cursor with
  | zero => exact Extent.fuel
  | succ n ih =>
    rw [CoreJS.collectIterator]
    refine bind (iteratorStep calls get cursor true) ?_
    rintro (_ | ⟨value, next⟩)
    · exact pure _
    · exact map _ (ih next)

theorem iteratorValues (fuel : Nat) (source : Val) :
    Extent (CoreJS.iteratorValues fuel call source) :=
  (getIterator calls get source).bind (collectIterator calls get fuel)

end CoreJS.Machine.Extent

end

module

public import EsmSplit.CoreJS.MachineExtent

public section

namespace CoreJS.Machine.Extent

variable {W : World}

private theorem readSet (receiver : Val) : Extent (CoreJS.readSet receiver : M W (List SetKey)) := by
  unfold CoreJS.readSet
  repeat' extent_step

private theorem readMap (receiver : Val) : Extent (CoreJS.readMap receiver : M W (List (SetKey × Val))) := by
  unfold CoreJS.readMap
  repeat' extent_step

/-- [Set.prototype.add](https://tc39.es/ecma262/#sec-set.prototype.add),
[Map.prototype.set](https://tc39.es/ecma262/#sec-map.prototype.set) and
[WeakSet.prototype.add](https://tc39.es/ecma262/#sec-weakset.prototype.add)
may change collection data. The local reads and writes also cover brand
errors, unsupported keys and an existing key aliasing the receiver. -/
theorem collectionCall (writes : ∀ a update, Extent (CoreJS.writeObj a update : M W Unit))
    (op : CollectionCall) (receiver : Val) (args : List Val) :
    Extent (op.run receiver args : M W Val) := by
  cases op <;> simp only [CollectionCall.run, setAdd, setHas, setSize, mapHas, mapGet,
    mapSet, weakSetHas, weakSetAdd]
  all_goals
    repeat' first
      | with_reducible exact readSet _
      | with_reducible exact readMap _
      | with_reducible exact writes _ _
      | extent_step

/-- [CreateMapIterator](https://tc39.es/ecma262/#sec-createmapiterator),
restricted to values. The cursor retains the live Map address. -/
theorem mapValues (receiver : Val) : Extent (CoreJS.mapValues receiver : M W Val) := by
  unfold CoreJS.mapValues
  repeat' first | with_reducible exact readMap _ | extent_step

/-- [CreateArrayIterator](https://tc39.es/ecma262/#sec-createarrayiterator)
for the modeled object receivers of Array.prototype.values. -/
theorem arrayValues (receiver : Val) : Extent (CoreJS.arrayValues receiver : M W Val) := by
  unfold CoreJS.arrayValues arrayValuesSource
  repeat' extent_step

private theorem atCursor (brand : ValueIteratorBrand) (source : Addr) (index : Nat) :
    Extent (valueAtCursor brand source index : M W (Option Val)) := by
  unfold valueAtCursor
  repeat' first | with_reducible exact readMap _ | extent_step

/-- [CreateIterResultObject](https://tc39.es/ecma262/#sec-createiterresultobject)
allocates in the active row for both the yield and exhaustion cases. -/
theorem iteratorResult (value : Val) (done : Bool) :
    Extent (CoreJS.iteratorResult value done : M W Val) := by
  unfold CoreJS.iteratorResult
  repeat' extent_step

/-- Map and Array value iterators re-read the source on each step.
Advancing the index or clearing the source updates one cursor slot. -/
theorem valueIteratorNext (brand : ValueIteratorBrand) (receiver : Val) :
    Extent (CoreJS.valueIteratorNext brand receiver : M W Val) := by
  unfold CoreJS.valueIteratorNext
  repeat' first
    | with_reducible exact atCursor _ _ _
    | with_reducible exact iteratorResult _ _
    | extent_step

end CoreJS.Machine.Extent

end

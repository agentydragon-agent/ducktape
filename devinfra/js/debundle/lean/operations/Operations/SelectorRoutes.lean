module

public import Operations.SelectorResolution

@[expose] public section

namespace EsmSplit.Approaches.Operations.NamedSlices

/-- Physical selection in a single source chunk, retaining the logical owner
and the original split-node ordinals in their execution order. -/
structure Slice where
  logicalOwner : String
  physicalOwner : String
  units : List Nat
  deriving BEq, Repr, DecidableEq

end EsmSplit.Approaches.Operations.NamedSlices

end

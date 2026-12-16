module

public import EsmSplit.CoreJS.State

@[expose] public section

namespace CoreJS.RetainedCallback

/-- A host step can remember a handle in private state without changing the
table that resolves handles or the store that the closure reads. -/
def withHostState {W : World} (s : State W) (state : W.σ) : State W :=
  { s with world := { s.world with state } }

end CoreJS.RetainedCallback

end

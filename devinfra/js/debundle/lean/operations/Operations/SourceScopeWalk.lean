module

public import Operations.SharedPrefix

@[expose] public section

namespace EsmSplit.Approaches.Operations.SourceScopeWalk

open CoreJS

/-- Prepare results in source order, where consecutive linked rows usually share
their module scope. Only the last binding index survives a scope change. -/
def collect (visit : (u : LinkedUnit) → SharedPrefix.IndexFor u.env → α)
    (prev : Option ScopeIndex) : List LinkedUnit → List α
  | [] => []
  | u :: us =>
    let idx := ScopeIndex.of u.env.vars prev
    visit u idx :: collect visit (some idx.val) us

/-- An exact indexed visitor gives the same list, including failures, as resolving
each actual row independently. The initial cache need not come from these rows. -/
theorem collect_eq (visit : (u : LinkedUnit) → SharedPrefix.IndexFor u.env → α)
    (ref : LinkedUnit → α) (exact : ∀ u i, visit u i = ref u)
    (us : List LinkedUnit) (prev : Option ScopeIndex) :
    collect visit prev us = us.map ref := by
  induction us generalizing prev with
  | nil => rfl
  | cons u us ih => simp only [collect, exact, ih, List.map_cons]

end EsmSplit.Approaches.Operations.SourceScopeWalk

end

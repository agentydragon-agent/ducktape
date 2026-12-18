module

public import Operations.GuardedSeed

@[expose] public section

namespace EsmSplit.Approaches.Operations.PreparedSeed

open CoreJS GuardedSeed

private def via (env : Env) (x seed : Name) (get : Name → Option Addr)
    (exact : ∀ k, get k = env.vars.lookup k) : Option (Row env x seed) := do
  let dest ← (get x).attach
  let src ← (get seed).attach
  return ⟨dest.val, src.val, (exact x).symm.trans dest.property,
    (exact seed).symm.trans src.property⟩

/-- The caller may share the index while the captured binding list stays equal.
No current cell value, writability, or initialization fact is cached. -/
def resolve (env : Env) (index : SharedPrefix.IndexFor env) (x seed : Name) :
    Option (Row env x seed) :=
  via env x seed (fun k => index.val.map[k]?) (fun k => index.val.exact k |>.trans (by rw [index.property]))

/-- Equality includes failure and the selected addresses, even when keys repeat
or two different names denote the same cell. -/
theorem resolve_eq (env : Env) (index : SharedPrefix.IndexFor env) (x seed : Name) :
    resolve env index x seed = GuardedSeed.resolve? env x seed := by
  have same (get : Name → Option Addr) (h : ∀ k, get k = env.vars.lookup k) :
      via env x seed get h = GuardedSeed.resolve? env x seed := by
    have eq : get = fun k => env.vars.lookup k := funext h
    subst get
    rfl
  unfold resolve
  exact same (fun k => index.val.map[k]?) (fun k => (index.val.exact k).trans (by rw [index.property]))

end EsmSplit.Approaches.Operations.PreparedSeed

end

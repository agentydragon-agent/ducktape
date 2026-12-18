module

public import EsmSplit.CoreJS.ProgramLink

@[expose] public section

namespace CoreJS.HoistScope

/-- Only these rows initialize a function in the linker's hoisting pass. -/
def needed : Stmt → Bool
  | .funDecl _ | .opaque _ _ (_ :: _) _ _ => true
  | _ => false

/-- A cached index is usable only for the actual ordered bindings. Both
the reuse path and the rebuild return first-match lookup, including for
duplicate names, shadowed cells and misses. -/
theorem lookup (vars : List (Name × Addr)) (prev : Option ScopeIndex) (x : Name) :
    (ScopeIndex.of vars prev).val.map[x]? = vars.lookup x := by
  obtain ⟨i, hi⟩ := ScopeIndex.of vars prev
  exact (i.exact x).trans (congrArg (List.lookup x) hi)

theorem skip {u : LinkedUnit} (h : needed u.stmt = false) :
    initFunction (W := w) u = pure () := by
  obtain ⟨id, stmt, env⟩ := u
  cases stmt <;> try rfl
  · simp [needed, LinkedUnit.stmt] at h
  · rename_i code decls funs free action
    cases funs <;> simp_all [needed, LinkedUnit.stmt, initFunction]

/-- Cache the last scope that was actually needed. A different scope at
the next hoist still goes through the original exact check and fallback. -/
def run (prev : Option ScopeIndex) : List LinkedUnit → M w Unit
  | [] => pure ()
  | u :: rest =>
    if needed u.stmt then do
      let index := (ScopeIndex.of u.env.vars prev).val
      initFunctionIndexedBy index u
      run (some index) rest
    else run prev rest

theorem run_eq (prev : Option ScopeIndex) (us : List LinkedUnit) :
    run (w := w) prev us = initFunctions us := by
  induction us generalizing prev with
  | nil => rfl
  | cons u rest ih =>
    cases h : needed u.stmt with
    | false => simp [run, h, initFunctions, skip h, ih]
    | true => simp [run, h, initFunctions, initFunctionIndexedBy_eq (ScopeIndex.of u.env.vars prev).2, ih]

/-- Test seam for the real linker, with the same declarations, scopes and
hoisting order as linkUsingScopes. No model of the scope builder is assumed. -/
def link (p : Program) : M w (List (Module × Env)) := do
  let tops := p.tops
  checkIdentities tops
  let frames ← declareTops tops
  let linked ← lift (p.scopes frames p.loaded)
  run none ((unitsOf linked).mergeSort fun a b => decide (a.id ≤ b.id))
  pure linked

theorem link_eq (p : Program) : link (w := w) p = CoreJS.link p := by
  simp only [link, CoreJS.link, linkUsingScopes, run_eq]

end CoreJS.HoistScope
end

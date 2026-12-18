module

import Operations.PreparedSeed

open CoreJS EsmSplit.Approaches.Operations

private def cells (env : Env) (prev : Option ScopeIndex) (x s : Name) :=
  (PreparedSeed.resolve env (ScopeIndex.of env.vars prev) x s).map fun r => (r.dest, r.src)

public def main : IO Unit := do
  let a : Addr := ⟨1,2⟩
  let b : Addr := ⟨3,4⟩
  let env : Env := { vars := [("x",a),("s",a),("x",b)], this := .undef }
  let old := (ScopeIndex.of env.vars none).val
  let other := { env with vars := [("x",b),("s",a)] }
  unless cells env (some old) "x" "s" == some (a,a) &&
      cells env (some old) "missing" "s" == none &&
      cells env (some old) "x" "missing" == none &&
      cells other (some old) "x" "s" == some (b,a) do
    throw (IO.userError "lost first binding, alias, failure, or change of scope")

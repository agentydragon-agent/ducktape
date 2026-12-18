module

import Operations.CompatibleScope
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations OrderedMachine AlignedScalarRows AlignedScalarFixture

public def main : IO Unit := do
  let p ← IO.ofExcept sourceProgram
  let q ← IO.ofExcept (targetProgram false)
  let pair ← IO.ofExcept (checkProbePair p q)
  let rows := targetRows pair
  unless compatibleByShape rows ((ids rows).map (row pair)) do
    throw (IO.userError "aligned scalar rows refused")
  let env : Env := ⟨[], .undef, none⟩
  let u : LinkedUnit := (42, .expr .undef, env)
  if supported u.stmt then throw (IO.userError "fixture requires an unsupported statement")
  unless compatibleByShape [u] [u] do throw (IO.userError "equal scope refused")
  if compatibleByShape [u] [(42, u.stmt, {env with this := .null})] then
    throw (IO.userError "changed scope accepted without a grammar law")

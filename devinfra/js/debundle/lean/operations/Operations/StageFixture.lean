module

import Operations.Main

/-- Run Operations with the given tree as the candidate for publication. -/
public def main (args : List String) : IO UInt32 := do
  let some dir ← IO.getEnv "CANDIDATE_DIR" | throw (IO.userError "expected a candidate directory")
  EsmSplit.Approaches.Operations.main args (some ⟨dir⟩)

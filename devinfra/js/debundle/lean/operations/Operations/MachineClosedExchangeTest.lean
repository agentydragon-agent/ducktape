module

import Operations.Discover
import Operations.OperationLog

open EsmSplit.ModuleFiles EsmSplit.Approaches.Operations

/-- Strict startup would also succeed with evaluator placement and a separate
reached-state transfer. Check the saved proof on the CLI's graph and recipe. -/
public def main (args : List String) : IO Unit := do
  let [directory, name, recipe] := args | throw (IO.userError "expected directory, entry and recipe")
  let root : System.FilePath := directory
  let parsed ← loadModule (root / name)
  let entry ← IO.ofExcept (GraphModule.fromAST name parsed.program parsed.writtenImports)
  let input ← discover entry (← IO.ofExcept entry.dependencies) root false [] []
  let graph ← IO.ofExcept (GraphState.init [] name input)
  let [move] ← IO.ofExcept (Operation.parseLog (← readJson recipe))
    | throw (IO.userError "expected one move")
  let next ← IO.ofExcept ((graph.apply move []).mapError (·.reason))
  unless next.layout.proof matches .machine .. do
    throw (IO.userError "expected host-independent machine placement")

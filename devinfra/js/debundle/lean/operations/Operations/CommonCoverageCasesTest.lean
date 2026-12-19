module

import Operations.CommonCoverageCases
import Operations.ScalarSchedule

open EsmSplit.Approaches.Operations CommonCoverageCases

private def scalar : Validator := fun pair => do
  let ⟨w⟩ ← ScalarSchedule.check pair
  return ⟨w.exactLayout [], w.checkpoint⟩

public def main : IO Unit := run [("scalar full", @scalar, full)]

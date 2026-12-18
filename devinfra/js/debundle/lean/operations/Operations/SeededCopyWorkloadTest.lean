module

import Operations.SeededCopyWorkload
import Operations.AlignedScalarRows

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

public def main : IO Unit := do
  for wrong in [false,true] do
    let (p,q) := SeededCopyWorkload.programs 4 wrong
    let pair ← IO.ofExcept (checkProbePair p q)
    let ⟨_⟩ ← IO.ofExcept (AlignedScalarRows.check pair)
    unless AlignedScalarRows.source pair == [7,4,10,13,16,19] &&
        AlignedScalarRows.target pair == [7,4,10,16,13,19] do throw (IO.userError "wrong copy schedules")
    for prog in [p,q] do
      let .ok () t := Machine.runProgram World.probe [] 4 prog | throw (IO.userError "startup")
      unless t.cellAt ⟨20,0⟩ == some ⟨some (.bool (!wrong)), true⟩ do
        throw (IO.userError "last copy read the wrong import")

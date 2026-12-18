module

import Operations.SourceScopeWalk
import Operations.LinkedSeedCopies

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

public def main : IO Unit := do
  let p := LinkedSeedCopies.program false false
  let q := LinkedSeedCopies.program true false
  let pair ← IO.ofExcept (checkProbePair p q)
  for (rows, expected) in [(AlignedScalarRows.sourceRows pair, [2,3]),
                           (AlignedScalarRows.targetRows pair, [3,2])] do
    let cells := SourceScopeWalk.collect (fun u idx => match u.stmt with
      | .decl .var x (.var s) => (idx.val.map[x]?, idx.val.map[s]?)
      | _ => (none, none)) none rows
    let wanted : List (Option Addr × Option Addr) :=
      (none, none) :: expected.map fun region => (some ⟨region,0⟩, some ⟨1,0⟩)
    unless cells == wanted do throw (IO.userError "lost source order, destination, or shared seed")

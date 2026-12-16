module

public import Operations.MachineSchedule
public import Operations.SuspendExchange

@[expose] public section

/-! Check a changed schedule once. A shared prefix checked at the
minimum bound gives the same family of equalities as a static exchange. Equality before the FIFO
drain includes the saved activations, host state and handed objects.
A separate source witness is needed to establish a modeled ending. -/

namespace EsmSplit.Approaches.Operations.MachineFamily

open CoreJS CoreJS.LinkedBehavior OrderedMachine

structure Checked (p q : Program) : Type where
  sameExports : SameExports p q
  before : SameScheduleFrom 8 p q

def checkPair {p q : Program} (pair : CheckedProbePair p q) :
    Except String (Checked p q) := do
  let .isTrue publicNames := (inferInstance : Decidable (exportsMatchFrom pair.before pair.after = true))
    | throw "changed public cells"
  let count := exchangeCount (active pair.before) (active pair.after)
  let checked ← SuspendExchange.checkPair pair count 0
  return ⟨pair.sameExports publicNames, checked.schedule⟩

def check (p q : Program) : Except String (Checked p q) := do
  checkPair (← checkProbePair p q)

end EsmSplit.Approaches.Operations.MachineFamily

end

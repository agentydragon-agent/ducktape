module

public import Operations.MachineSchedule
public import Operations.SuspendExchange

@[expose] public section

/-! Check a changed schedule once. Its derivation does not inspect the
world, presentation, fuel or any execution. Equality before the FIFO
drain includes the saved activations, host state and handed objects.
A separate source witness is needed to establish a modeled ending. -/

namespace EsmSplit.Approaches.Operations.MachineFamily

open CoreJS CoreJS.LinkedBehavior OrderedMachine

structure Checked (p q : Program) : Type where
  sameExports : SameExports p q
  before : ∀ w d n, beforeJobs w d (n+8) p = beforeJobs w d (n+8) q

def check (p q : Program) : Except String (Checked p q) := do
  let pair ← checkProbePair p q
  let .isTrue publicNames := (inferInstance : Decidable (exportsMatchFrom pair.before pair.after = true))
    | throw "changed public cells"
  let us := active pair.before
  let vs := active pair.after
  let count := exchangeCount us vs
  let ⟨checked⟩ ← schedule pair count
  let some ⟨direct⟩ := MachineExchange.checkStatic? (us.take count) (vs.take count)
    | throw "unsupported static exchange"
  return ⟨pair.sameExports publicNames, fun w d n =>
    checked.before (n := n) (fun v display => congrFun (direct v n) (linkState v display pair.before.ready)) w d⟩

end EsmSplit.Approaches.Operations.MachineFamily

end

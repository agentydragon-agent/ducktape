module

public import Operations.MachineSchedule
public import EsmSplit.CoreJS.SuspendingEquivalence

public section

namespace EsmSplit.Approaches.Operations.MachineFamily.CheckedFor

open CoreJS CoreJS.LinkedBehavior

variable {worlds : World → Prop} {p q : Program}

/-- The fixed pair already has matching entry exports. Its admitted cut at
each original bound compares the whole result before the FIFO drain. On a
normal result, both machines give the identical state to the identical
continuation; an abrupt result or exhaustion bypasses the continuation. -/
theorem allOutcomes (c : CheckedFor worlds p q) :
    Machine.Suspending.Equivalent .allOutcomes worlds p q :=
  fun w hw d n => MachineCheckpoint.transfer (c.before w hw d n)

/-- The production machine's existing observers: upToStop includes stopped
observations, whereas endings retains normal results and user throws. -/
theorem observations (c : CheckedFor worlds p q) (level : Strength) :
    Machine.Suspending.Equivalent level worlds p q :=
  Machine.Suspending.Equivalent.of_runs level c.allOutcomes

/-- Transfer a bounded normal source run, with its final state. The cut alone
also permits matching throws, stops or fuel and cannot establish completion. -/
theorem normalAt (c : CheckedFor worlds p q) {w : World} (hw : worlds w) {d n final}
    (source : Machine.runProgram w d n p = .ok () final) :
    Machine.runProgram w d n q = .ok () final :=
  (c.allOutcomes w hw d n).symm.trans source

end EsmSplit.Approaches.Operations.MachineFamily.CheckedFor

end

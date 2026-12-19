module

public import Operations.ArithmeticAudit

public section

namespace EsmSplit.Approaches.Operations.ArithmeticCut

open CoreJS CoreJS.LinkedBehavior ArithmeticPlacement

/-- Only a normally completed, budgeted prefix reaches the next exchange. Its full
state, including the display and host fields, is the transported probe poststate. -/
theorem evalState {s pre w d n t} (b : Budget s pre)
    (hit : runUnits n pre (linkState w d s) = .ok () t) : t = linkState w d b.next := by
  rw [b.rows.eval w d n] at hit
  split at hit <;> cases hit
  rfl

theorem machineState {s pre w d n t} (b : Budget s pre)
    (hit : Machine.runUnits n pre (linkState w d s) = .ok () t) : t = linkState w d b.next := by
  rw [b.toPrefixBudget.run n w trivial d] at hit
  split at hit <;> cases hit
  rfl

/-- Compare at the state the prefix supplied, with the original runner and fuel. -/
theorem evalAtCut {s pre us vs w d n t} (b : Budget s pre) (c : Comparison b.next us vs)
    (hit : runUnits n pre (linkState w d s) = .ok () t) : runUnits n us t = runUnits n vs t := by
  rw [evalState b hit]
  exact c.runs w d n

theorem machineAtCut {s pre us vs w d n t} (b : Budget s pre) (c : Comparison b.next us vs)
    (hit : Machine.runUnits n pre (linkState w d s) = .ok () t) :
    Machine.runUnits n us t = Machine.runUnits n vs t := by
  rw [machineState b hit]
  exact c.machine w d n

end EsmSplit.Approaches.Operations.ArithmeticCut

end

module

public import Operations.JointPlacement

public section

namespace EsmSplit.Approaches.Operations.RecordTest
open CoreJS CoreJS.LinkedBehavior

theorem probeReady (l : CheckedLink p World.probe []) : linkState World.probe [] l.ready = l.ready :=
  (Res.ok.inj ((link_from_probe l World.probe []).symm.trans l.equation)).2

/-- Check the last short and first successful evaluator runs on one order.
The swap certificate transports both results, including the complete post-state. -/
def evalCut (s : State w) (us vs : List LinkedUnit) (low : Nat)
    (same : ∀ n, runUnits n us s = runUnits n vs s) :
    IO {t // runUnits low vs s = .fuel ∧ runUnits (low+1) vs s = .ok () t} := do
  match short : runUnits low us s, done : runUnits (low+1) us s with
  | .fuel, .ok () t => return ⟨t, (same low).symm.trans short, (same (low+1)).symm.trans done⟩
  | _, _ => throw (IO.userError s!"expected evaluator exhaustion at {low} and completion at {low+1}")

end EsmSplit.Approaches.Operations.RecordTest
end

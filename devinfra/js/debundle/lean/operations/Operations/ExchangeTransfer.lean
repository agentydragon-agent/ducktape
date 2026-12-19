module

public import Operations.MachineBeforeJobs
public import Operations.MachineExchangePlan
public import Operations.MachineLiteralScript

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

variable {ps : List HostPromise} {p q : Program}

/-- Without evidence for this host, replay a conditional exchange from
its prepared rows just like a script. -/
def ExchangePlan.machineRoute : ExchangePlan ps p q → MachineRoute p q
  | .machine checked => .certified checked
  | .conditional _ work plan => .script work plan
  | .script work plan => .script work plan
  | .initial same => .initial same

/-- Reuse a saved family, or prove the specific script on the checked prefix,
including the first transition, export boundary, and remaining rows. -/
def ExchangePlan.checkedFor? (plan : ExchangePlan ps p q) (pair : CheckedProbePair p q) :
    Option (PLift (MachineFamily.CheckedFor (HostPromise.Worlds ps) p q)) :=
  match plan with
  | .machine checked => some ⟨checked.sameExports, fun w _ => checked.before w⟩
  | .conditional proof _ _ => some ⟨proof⟩
  | .initial same => MachineFamily.initialFor? ps pair same
  | .script work steps => do
    let script := Thunk.mk fun _ => steps.materialize
    let ⟨runs⟩ ← MachineLiteralScript.prepared? work script <|>
      LinkedPivotPlacement.compare? work.pair.before.ready work.left work.right script.get
    let ⟨lift⟩ ← (MachineFamily.checkedLift work none).toOption
    return ⟨lift.lift _ (fun w _ => runs w trivial)⟩

end EsmSplit.Approaches.Operations

end

module

public import Operations.MachineCheckpoint
public import Operations.OrderedMachine
public import Operations.SelectorRealization

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedClauseTest

open CoreJS CoreJS.LinkedBehavior

variable {p q r : Program}

/-- Compare the whole checkpoint, including suspended frames and pending jobs.
An inert declaration can consume two ticks before the next statement runs. -/
def SameSchedule (p q : Program) : Prop :=
  ∀ w d (n : Nat), beforeJobs w d (n + 2) p = beforeJobs w d (n + 2) q

/-- Two layouts checked against the same installation need no small-bound
purity assumption on that installation to compare their checkpoints. -/
theorem SameSchedule.ofCommon (left : SameSchedule p q) (right : SameSchedule p r) :
    SameSchedule q r :=
  fun w d n => (left w d n).symm.trans (right w d n)

/-- Use the cached links once. The scope check is additional to the ordered
tag. The machines reach the same nonfuel results, including abrupt exits.
The bounds at which a result first appears may differ. -/
theorem ofOrdered (links : HoistedFunctionLink.OrderedLinks p q) (pair : CheckedProbePair p q)
    (ok : OrderedMachine.compatible (OrderedMachine.active pair.before)
      (OrderedMachine.active pair.after) = true) :
    SameSchedule p q ∧ ∀ w d result,
      Machine.Suspending.Ends w d p result ↔ Machine.Suspending.Ends w d q result := by
  have ev := OrderedMachine.evidence links pair.before pair.after ok
  refine ⟨?_, ev.ends pair⟩
  intro w d n
  let l := pair.before.forWorld w d
  let r := pair.after.forWorld w d
  simp only [beforeJobs, M.bind_apply, l.equation, r.equation]
  exact ev.units l r (n + 2) (.inl (by omega))

/-- The ordered link already accounts for empty schedules at zero fuel.
Exactly the one-tick comparison remains for every-bound machine equality. -/
theorem SameSchedule.allOutcomes_iff (same : SameSchedule p q)
    (links : HoistedFunctionLink.OrderedLinks p q) (worlds : World → Prop) :
    Machine.Suspending.Equivalent .allOutcomes worlds p q ↔
      ∀ w, worlds w → ∀ d, Machine.runProgram true w d 1 p = Machine.runProgram true w d 1 q := by
  constructor
  · exact fun h w hw d => h w hw d 1
  intro one w hw d fuel
  match fuel with
  | 0 =>
    apply MachineCheckpoint.transfer
    obtain ⟨pair, ready, _, empty, _, _⟩ := links
    have zero (us : List LinkedUnit) (s : State w) :
        Machine.runUnits true 0 us s = if us.isEmpty then .ok () s else .fuel := by
      cases us <;> rfl
    simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d,
      link_from_probe pair.after w d, zero, empty, ready]
  | 1 => exact one w hw d
  | n + 2 => exact MachineCheckpoint.transfer (same w d n)

/-- Only a normal source run in an admitted world supplies startup progress. -/
theorem SameSchedule.startup {ps w d n} (same : SameSchedule p q)
    (completed : StartupCompletes ps p d w (n + 2)) : MatchedStartup ps p q d :=
  completed.transfer (MachineCheckpoint.transfer (same w d n))

open ModuleFiles Resolved SelectorReadback SelectorCoverage SelectorRealization

/-- Use the actual selector installation after retained renames. Both runs
use the final display. The existing full readback supplies the output identity. -/
theorem staged {initial : GraphState} {existing : List String} {mode : Bool} {input : GraphInput}
    {sources : List (SelectorResolution.Checked input)} {excluded : List ChunkOwner}
    {attempts : List Move} {run : Selection initial existing mode} {failed : Refusals run}
    {scan : Facts} {enabled : Bool} {plan : Plan run scan enabled} {tree actual output}
    (files : Installed sources excluded attempts run failed plan tree actual output)
    (ordered : (plan.names.state.layout.proof matches .ordered _) = true)
    (pair : CheckedProbePair plan.names.state.installed plan.names.state.layout.installed)
    (ok : OrderedMachine.compatible (OrderedMachine.active pair.before)
      (OrderedMachine.active pair.after) = true)
    {w n} (completed : StartupCompletes plan.names.state.promises plan.names.state.installed
      plan.names.state.startupDisplay w (n + 2)) :
    plan.names.state.CertifiedOutput actual output ∧
    SameSchedule plan.names.state.installed output ∧
    ∀ world d result, Machine.Suspending.Ends world d plan.names.state.installed result ↔
      Machine.Suspending.Ends world d output result := by
  obtain rfl := files.target
  have links := plan.names.state.orderedLinks (by
    cases h : plan.names.state.layout.proof <;> simp [h] at ordered ⊢)
  obtain ⟨same, ends⟩ := ofOrdered links pair ok
  exact ⟨(files.readback (fun _ => same.startup completed)).certified, same, ends⟩

end EsmSplit.Approaches.Operations.OrderedClauseTest

end

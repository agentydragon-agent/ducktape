module

public import EsmSplit.CoreJS.MachineEnterBindFrame
public import EsmSplit.CoreJS.MachineEnterFrame
public import EsmSplit.CoreJS.MachineEnterStatementsFrame
public import EsmSplit.CoreJS.MachineResumeAll
public import EsmSplit.CoreJS.MachineStepFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}

/-- Preserve the inaccessible region and protected cells across each machine
run, including nested calls, construction, suspension and resumption. -/
theorem allFrames (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (fuel : Nat) : InvocationFrames W G r R A fuel ∧ RunFrame W G r R A fuel := by
  refine executionFrames away objects cells intrinsic
    (advance_reachFrame away cells intrinsic ?_ (fun _ => resume_reachFrame_all away objects cells intrinsic)) fuel
  intro n prev _ c safe
  cases c with
  | expr => exact enter_expr_reachFrame away objects cells intrinsic safe
  | bind => exact enter_bind_reachFrame away (intrinsic _) (intrinsic _) intrinsic (intrinsic _) prev _ _ _ _ safe
  | bindProps => exact enter_bindProps_reachFrame _ _ _ _ safe
  | bindElems => exact enter_bindElems_reachFrame away (intrinsic _) (intrinsic _) intrinsic prev _ _ _ _ _ safe
  | bindRest => exact enter_bindRest_reachFrame away objects (intrinsic _) (intrinsic _) intrinsic (intrinsic _) prev _ _ _ _ safe
  | stmt => exact enter_stmt_reachFrame away objects cells intrinsic prev safe
  | forOfTurn => exact enter_forOfTurn_reachFrame away objects cells intrinsic safe
  | forOfNext => exact enter_forOfNext_reachFrame away intrinsic prev safe
  | stmts => exact enter_stmts_reachFrame safe
  | loop => exact enter_loop_reachFrame safe
  | ret => exact enter_ret_reachFrame safe
  | raise => exact enter_raise_reachFrame safe
  | args => exact enter_args_reachFrame safe
  | target => exact enter_target_reachFrame safe
  | props => exact enter_props_reachFrame safe
  | members => exact enter_members_reachFrame safe
  | fields => exact enter_fields_reachFrame safe
  | chain => exact enter_chain_reachFrame safe

end CoreJS.Machine

end

module

public import EsmSplit.CoreJS.MachineResumeAssignmentFrame
public import EsmSplit.CoreJS.MachineResumeBindingFrame
public import EsmSplit.CoreJS.MachineResumeClassesFrame
public import EsmSplit.CoreJS.MachineResumeExpressions
public import EsmSplit.CoreJS.MachineResumeObjectsFrame
public import EsmSplit.CoreJS.MachineResumePropertiesFrame
public import EsmSplit.CoreJS.MachineResumeStatementsFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop} {n : Nat}

/-- A continuation can use the delivered value, its own saved roots,
fresh storage and intrinsics. Its nested calls and class initializers
run at the smaller bound supplied by the enclosing step. -/
theorem resume_reachFrame_all (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cells : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (prev : InvocationFrames W G r R A n) (runs : RunFrame W G r R A n)
    (result : Ret) (f : Frame) (safe : result.Safe A) (roots : ∀ node ∈ CoreJS.Frame.nodes f, A node) :
    ReachFrame G r R [] A (Config.Safe A) (resume (hooks W n) result f) := by
  refine resumeStep_reachFrame ?_ result f safe roots
  intro family
  cases family with
  | classes => exact resumeClasses_reachFrame away objects cells intrinsic prev runs
  | properties => exact resumeProperties_reachFrame away intrinsic prev
  | assignment => exact resumeAssignment_reachFrame away objects intrinsic prev
  | expressions => exact resumeExpressions_reachFrame away objects intrinsic prev
  | objects => exact resumeObjects_reachFrame away objects cells intrinsic prev
  | binding => exact resumeBinding_reachFrame away intrinsic prev
  | statements => exact resumeStatements_reachFrame away cells intrinsic prev

end CoreJS.Machine

end

module

public import EsmSplit.CoreJS.MachineRunFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}
  {result : Ret} {n : Nat}

/-- Consuming a machine result checks its kind before exposing its
payload. A mismatch stops the machine without producing a value. -/
theorem Ret.Safe.valFramed (safe : result.Safe A) :
    ReachFrame G r R [] A (SafeVal A) (result.val? : M W Val) := by
  cases result
  case val => exact reachFrame_pure r R [] A _ safe
  all_goals exact reachFrame_unknown r R [] A _ _

theorem Ret.Safe.valsFramed (safe : result.Safe A) :
    ReachFrame G r R [] A (fun vs => ∀ v ∈ vs, SafeVal A v) (result.vals? : M W (List Val)) := by
  cases result
  case vals => exact reachFrame_pure r R [] A _ safe
  all_goals exact reachFrame_unknown r R [] A _ _

theorem Ret.Safe.refFramed (safe : result.Safe A) :
    ReachFrame G r R [] A (fun location => ∀ node ∈ location.nodes, A node) (result.ref? : M W Ref) := by
  cases result
  case ref => exact reachFrame_pure r R [] A _ safe
  all_goals exact reachFrame_unknown r R [] A _ _

theorem Ret.Safe.unitFramed (safe : result.Safe A) :
    ReachFrame G r R [] A (fun _ => True) (result.unit? : M W Unit) := by
  cases result
  case unit => exact reachFrame_pure r R [] A _ safe
  all_goals exact reachFrame_unknown r R [] A _ _

theorem Ret.Safe.keysFramed (safe : result.Safe A) :
    ReachFrame G r R [] A (fun _ => True) (result.keys? : M W (List (Bool × PropertyKey))) := by
  cases result
  case keys => exact reachFrame_pure r R [] A _ safe
  all_goals exact reachFrame_unknown r R [] A _ _

theorem Ret.Safe.flowFramed (safe : result.Safe A) :
    ReachFrame G r R [] A (fun flow => ∀ v, flow = .ret v → SafeVal A v) (result.flow? : M W Flow) := by
  cases result
  case flow => exact reachFrame_pure r R [] A _ safe
  all_goals exact reachFrame_unknown r R [] A _ _

theorem give_reachFrame (safe : result.Safe A) :
    ReachFrame G r R [] A (Config.Safe A) (give result : M W Next) :=
  reachFrame_pure r R [] A _ ⟨safe, by simp⟩

/-- Partition the continuation frames by the operation resumed. This
classification is only for proofs; the machine dispatches on the frame. -/
inductive ResumeFamily where
  | classes | properties | assignment | expressions | objects | binding | statements

@[expose] def resumeFamily : Frame → ResumeFamily
  | .baseClassMembers .. | .derivedParent .. | .derivedMembers .. | .memberKey ..
  | .membersCons .. | .fieldValue .. => .classes
  | .getBase .. | .getKey .. | .superGetKey .. | .chainBase .. | .chainGet .. | .chainCall ..
  | .hasKey .. | .hasBase .. | .deleteBase .. | .deleteKey .. => .properties
  | .assignTarget .. | .assignPut .. | .assignOpTarget .. | .assignOpRhs ..
  | .assignLogicalTarget .. | .updateTarget .. | .targetBase .. | .targetKey ..
  | .targetSuperKey .. => .assignment
  | .callCallee .. | .callArgs .. | .methodBase .. | .methodKey .. | .superCallKey ..
  | .newCallee .. | .newArgs .. | .primArgs .. | .unaryOperand .. | .binaryLeft ..
  | .binaryRight .. | .logicalLeft .. | .condTest .. | .seqLeft .. | .argHead ..
  | .argTail .. => .expressions
  | .objectDone .. | .arrayDone | .propsRest .. | .propKey .. | .propValue ..
  | .propSpread .. | .propProto .. => .objects
  | .bindPropKey .. | .bindPropsRest .. | .bindElemGuard .. | .bindDefault .. => .binding
  | .exprStmt | .declStmt .. | .bindStmt .. | .unitNormal | .retStmt | .iteTest ..
  | .loopInit .. | .loopTest .. | .loopBody .. | .loopPostTest .. | .loopUpdate ..
  | .breakScope | .forOfSource .. | .forOfBound .. | .forOfTurn .. | .labelScope ..
  | .labelContinue .. | .throwStmt | .catch .. | .finally .. | .afterFinally ..
  | .stmtsRest .. => .statements

abbrev ResumeFramed (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (A : HeapNode → Prop) (n : Nat) (family : ResumeFamily) :=
  ∀ (result : Ret) (f : Frame), resumeFamily f = family → result.Safe A →
    (∀ node ∈ CoreJS.Frame.nodes f, A node) →
    ReachFrame G r R [] A (Config.Safe A) (resume (hooks W n) result f)

theorem resumeStep_reachFrame (family : ∀ k, ResumeFramed W G r R A n k)
    (result : Ret) (f : Frame) (safe : result.Safe A) (roots : ∀ node ∈ CoreJS.Frame.nodes f, A node) :
    ReachFrame G r R [] A (Config.Safe A) (resume (hooks W n) result f) :=
  family (resumeFamily f) result f rfl safe roots

end CoreJS.Machine

end

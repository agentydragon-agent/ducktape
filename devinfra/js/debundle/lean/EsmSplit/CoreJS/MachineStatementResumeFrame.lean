module

public import EsmSplit.CoreJS.MachineExceptionFrame
public import EsmSplit.CoreJS.MachineRunFrame

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

theorem valResult_frame (out : Ret) (safe : ResultSafe A out) :
    ReachFrame G r R cells A (SafeVal A) (out.val? : M W Val) := by
  cases out
  case val v => exact reachFrame_pure r R cells A v safe
  all_goals exact reachFrame_unknown r R cells A _ _

theorem flowResult_frame (out : Ret) (safe : ResultSafe A out) :
    ReachFrame G r R cells A (FlowSafe A) (out.flow? : M W Flow) := by
  cases out
  case flow f => exact reachFrame_pure r R cells A f safe
  all_goals exact reachFrame_unknown r R cells A _ _

theorem giveFlow_frame (f : Flow) (safe : FlowSafe A f) :
    ReachFrame G r R cells A (ConfigSafe A) (give (.flow f) : M W Next) :=
  reachFrame_pure r R cells A (Control.ret (.flow f), ([] : List Frame)) ⟨safe, by simp [SavedRoots]⟩

/-- The declaration target of a suspended await writes an existing var
binding, but initializes a lexical binding. Both can throw. -/
theorem resumeDeclStmt_frame (away : Away r R A) (h : Hooks W) (out : Ret)
    (safe : ResultSafe A out) (env : Env) (kind : DeclKind) (x : Name) (he : Env.Safe A env) :
    ReachFrame G r R cells A (ConfigSafe A) (resume h out (.declStmt env kind x)) := by
  simp only [resume]
  apply (valResult_frame out safe).bind
  intro v hv
  split
  · apply (reachFrame_writeVar away env x v he hv).bind
    exact fun _ _ => giveFlow_frame _ (FlowSafe.normal A)
  · apply (reachFrame_initVar away env x v he hv).bind
    exact fun _ _ => giveFlow_frame _ (FlowSafe.normal A)

/-- After a normal finalizer the saved throw escapes through guarded;
an abrupt finalizer overrides the saved completion. -/
theorem resumeAfterFinally_frame (h : Hooks W) (out : Ret) (safe : ResultSafe A out)
    (body : Except Val Flow) (saved : CompletionSafe A body) :
    ReachFrame G r R cells A (ConfigSafe A) (resume h out (.afterFinally body)) := by
  simp only [resume]
  apply (flowResult_frame out safe).bind
  intro flow ok
  cases flow
  case normal =>
    cases body with
    | ok f => exact giveFlow_frame f saved
    | error v => exact reachFrame_errorValue v saved
  all_goals exact giveFlow_frame _ ok

/-- Statement continuations whose successor depends only on the result
and the top frame, without evaluating a new expression in the step. -/
def StatementResume : Frame → Prop
  | .exprStmt | .declStmt .. | .bindStmt .. | .unitNormal | .retStmt | .throwStmt
  | .catch .. | .finally .. | .afterFinally .. | .stmtsRest .. => True
  | _ => False

theorem resumeStatement_frame (away : Away r R A) (h : Hooks W) (out : Ret)
    (f : Frame) (kind : StatementResume f) (safe : ResultSafe A out)
    (roots : ∀ n ∈ CoreJS.Frame.nodes f, A n) :
    ReachFrame G r R cells A (ConfigSafe A) (resume h out f) := by
  cases f <;> try exact False.elim kind
  case exprStmt =>
    simp only [resume]
    apply (valResult_frame out safe).bind
    exact fun _ _ => giveFlow_frame _ (FlowSafe.normal A)
  case declStmt env decl x => exact resumeDeclStmt_frame away h out safe env decl x roots
  case bindStmt env decl pattern =>
    simp only [resume]
    apply (valResult_frame out safe).bind
    intro value ok
    apply reachFrame_pure r R cells A
    exact ⟨⟨roots, ok⟩, by simp [SavedRoots, CoreJS.Frame.nodes]⟩
  case unitNormal =>
    simp only [resume]
    have unit : ReachFrame G r R cells A (fun _ => True) (out.unit? : M W Unit) := by
      cases out
      case unit => exact reachFrame_pure r R cells A () trivial
      all_goals exact reachFrame_unknown r R cells A _ _
    exact unit.bind fun _ _ => giveFlow_frame _ (FlowSafe.normal A)
  case retStmt =>
    simp only [resume]
    apply (valResult_frame out safe).bind
    exact fun v ok => giveFlow_frame (.ret v) (FlowSafe.ret ok)
  case throwStmt =>
    simp only [resume]
    apply (valResult_frame out safe).bind
    exact fun v ok => reachFrame_errorValue v ok
  case «catch» =>
    simp only [resume]
    apply (flowResult_frame out safe).bind
    exact fun flow ok => giveFlow_frame flow ok
  case «finally» env stmt =>
    simp only [resume]
    apply (flowResult_frame out safe).bind
    intro flow ok
    apply reachFrame_pure r R cells A
    exact ⟨roots, (afterFinally_roots (.ok flow) []).mpr ⟨ok, by simp [SavedRoots]⟩⟩
  case afterFinally body =>
    have saved : SavedRoots A [.afterFinally body] := by simpa [SavedRoots] using roots
    exact resumeAfterFinally_frame h out safe body ((afterFinally_roots body []).mp saved).1
  case stmtsRest env ss =>
    simp only [resume]
    apply (flowResult_frame out safe).bind
    intro flow ok
    cases flow
    case normal =>
      apply reachFrame_pure r R cells A
      exact ⟨roots, by simp [SavedRoots]⟩
    all_goals exact giveFlow_frame _ ok

end CoreJS.Machine

end

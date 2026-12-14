module

public import Operations.RecursiveSourceFrame

public section

namespace EsmSplit.Approaches.Operations.RecursiveSource

open CoreJS LiveClosureSource

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
    {cells : List (Option Addr)} {A : HeapNode → Prop}
    (away : Away r R A)
    (fresh : ∀ a : Addr, Runs G r a.region → A (.obj a) ∧ A (.cell a))
    (roots : ∀ i, A (.obj ⟨0, i⟩))
    {p : CallableReceiver.Plan} {tree : ModuleFiles.Readback}
    (source : Option (View p tree))

include away fresh roots

/-- Only a root call or the final binary conversion gets the recursive
dispatcher. Operands, arguments and getter dispatch keep their stock fuel. -/
theorem rhs_frame (fuel : Nat) (env : Env) (safe : Env.Safe A env) (e : Expr) :
    ReachFrame G r R cells A (SafeVal A) (rhs (call (W := W) source) fuel env e) := by
  cases fuel with
  | zero => exact reachFrame_fuel
  | succ n =>
    have prev := evaluatorFramesIn W away fresh roots n
    have eval := fun x => prev.expr cells env x safe
    have framed := call_frame (W := W) (cells := cells) away fresh roots source n
    have site := site_frame framed eval (fun es => prev.args cells env es safe)
      (reachFrame_getProp away (callFn n) (prev.call cells) (roots _) (roots _) roots)
      (fun x => (evaluatorFramesIn W away fresh roots (n + 1)).expr cells env x safe)
    cases e <;> simp only [rhs] <;> try exact site _
    case binary op a b =>
      exact (eval a).bind fun x hx => (eval b).bind fun y hy =>
        reachFrame_applyBinary away framed op x y hx hy

/-- Frame the actual initializer and binding write; every other statement
uses the ordinary evaluator, including a declaration at zero fuel. -/
theorem step_frame (fuel : Nat) (env : Env) (safe : Env.Safe A env) (st : CoreJS.Stmt) :
    ReachFrame G r R cells A (FlowSafe A) (step (call (W := W) source) fuel env st) := by
  unfold step
  split
  · rename_i n name e
    apply (rhs_frame away fresh roots source n env safe e).bind
    intro v hv
    exact (reachFrame_initVar away env name v safe hv).bind fun _ _ =>
      reachFrame_pure r R cells A Flow.normal (FlowSafe.normal A)
  · exact (evaluatorFramesIn W away fresh roots _).stmt cells env _ safe

end EsmSplit.Approaches.Operations.RecursiveSource

end

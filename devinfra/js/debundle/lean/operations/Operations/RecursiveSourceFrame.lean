module

public import Operations.RecursiveSource
public import EsmSplit.CoreJS.EvaluatorFrame

public section

namespace EsmSplit.Approaches.Operations.RecursiveSource

open CoreJS LiveClosureSource

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
    {cells : List (Option Addr)} {A : HeapNode → Prop}
    (away : Away r R A)
    (fresh : ∀ a : Addr, Runs G r a.region → A (.obj a) ∧ A (.cell a))
    (roots : ∀ i, A (.obj ⟨0, i⟩))

include away fresh roots

/-- Only the root of a single return can use the continuation. The three
ticks and every other statement shape keep the stock evaluator's bound. -/
theorem body_frame {next : Call W} (framed : CallFramed G r R cells A next)
    (fuel : Nat) (env : Env) (safe : Env.Safe A env) (ss : List CoreJS.Stmt) :
    ReachFrame G r R cells A (FlowSafe A) (body next fuel env ss) := by
  have stock := evaluatorFramesIn W away fresh roots
  unfold body
  split
  · rename_i e
    split
    · rename_i n
      have site := site_frame framed
        (fun e => (stock n).expr cells env e safe)
        (fun es => (stock n).args cells env es safe)
        (reachFrame_getProp away (callFn n) ((stock n).call cells) (roots _) (roots _) roots)
        (fun e => (stock (n + 1)).expr cells env e safe) e
      simp only [continueBody, ← bind_pure_comp, bind_assoc, pure_bind]
      exact site.bind fun v hv => reachFrame_pure r R cells A (Flow.ret v) (FlowSafe.ret hv)
    · exact (stock _).stmts cells env _ safe
  · exact (stock _).stmts cells env _ safe

/-- Apply the ordinary entry and return rules to the selected body. -/
theorem local_frame {next : Call W} (framed : CallFramed G r R cells A next)
    (n : Nat) (f : Func) (closed : Env) (this : Val) (args : List Val)
    (safe : Env.Safe A closed) (ht : SafeVal A this) (ha : ∀ v ∈ args, SafeVal A v) :
    ReachFrame G r R cells A (SafeVal A)
      (ordinaryCallBody (m := M W) (fun x => x)
        (if f.kind = .normal then body next n else execStmts n) f closed this args) := by
  have proto (k : FuncKind) : A (.obj k.instanceProto) := by cases k <;> exact roots _
  have root (fn : Func) : A (.obj fn.intrinsicProto) := by
    unfold Func.intrinsicProto
    cases fn.kind <;> exact roots _
  apply (reachFrame_enterFunction away (fun a h => (fresh a h).2) proto root (roots _)
    (fun o ho => reachFrame_alloc o ho (fun a h => (fresh a h).1))
    f closed safe this ht args ha .undef (fun _ h => by cases h)).bind
  intro env henv
  have selected : ReachFrame G r R cells A (FlowSafe A)
      ((if f.kind = .normal then body next n else execStmts n) env f.body) := by
    split
    · exact body_frame away fresh roots framed n env henv f.body
    · exact (evaluatorFramesIn W away fresh roots n).stmts cells env f.body henv
  apply selected.bind
  intro flow hs
  cases flow
  case ret v => exact reachFrame_pure r R cells A v (hs v rfl)
  all_goals exact reachFrame_pure r R cells A Val.undef (fun _ h => by cases h)

variable {p : CallableReceiver.Plan} {tree : ModuleFiles.Readback}

/-- Only an object call on the intrinsic with an object receiver and a view
can take the source read. Other object calls retain ordinary dispatch. -/
theorem route_frame (source : Option (View p tree)) (n : Nat) {next : Call W}
    (framed : CallFramed G r R cells A next) :
    CallFramed G r R cells A (route source n next) := by
  intro callee this args hc ht ha
  have stock := (evaluatorFramesIn W away fresh roots (n + 1)).call cells callee this args hc ht ha
  cases callee <;> try exact stock
  case host name =>
    cases source <;> cases this <;> try exact stock
    rename_i view target
    cases args with
    | nil => exact stock
    | cons v rest =>
      cases v <;> try exact stock
      rename_i addr
      simp only [route]
      split
      · next h =>
          obtain ⟨_, rfl⟩ := h
          exact read_frame view away (safeVal_obj.mp ht) (safeVal_obj.mp (ha _ (by simp)))
      · exact stock
  rename_i a
  have regular := dispatchCall_reachFrame away (roots _) (roots _) (roots _) (roots _)
    (fun a h => (fresh a h).1)
    (fun code inner told _ => (evaluatorFramesIn W away fresh roots n).converse code inner told)
    (fun f => if f.kind = .normal then body next n else execStmts n)
    (local_frame away fresh roots framed n) (.obj a) this args hc ht ha
  cases source <;> cases this <;> try exact regular
  rename_i view addr
  simp only [route]
  split
  · subst a
    exact read_frame view away (safeVal_obj.mp hc) (safeVal_obj.mp ht)
  · exact regular

/-- The exact recursive loop frames every fuel, with or without a verified
view. The continuation receives the remaining fuel after the return site. -/
theorem call_frame (source : Option (View p tree)) (fuel : Nat) :
    CallFramed G r R cells A (call (W := W) source fuel) := by
  induction fuel using Nat.strongRecOn with
  | ind fuel ih =>
    cases fuel with
    | zero =>
      rw [call]
      exact (evaluatorFramesIn W away fresh roots 0).call cells
    | succ n =>
      rw [call]
      exact route_frame away fresh roots source n (ih (n - 3) (by omega))

end EsmSplit.Approaches.Operations.RecursiveSource

end

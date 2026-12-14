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

/-- Only a root call or the final binary conversion gets the recursive
dispatcher. Operands, arguments and getter dispatch keep their stock fuel. -/
theorem rhs_frame_of_calls {next : Nat → Call W}
    (calls : ∀ k, CallFramed G r R cells A (next k))
    (fuel : Nat) (env : Env) (safe : Env.Safe A env) (e : Expr) :
    ReachFrame G r R cells A (SafeVal A) (rhs next fuel env e) := by
  cases fuel with
  | zero => exact reachFrame_fuel
  | succ n =>
    have prev := evaluatorFramesIn W away fresh roots n
    have eval := fun x => prev.expr cells env x safe
    have framed := calls n
    have site := site_frame framed eval (fun es => prev.args cells env es safe)
      (reachFrame_getProp away (callFn n) (prev.call cells) (roots _) (roots _) roots)
      (fun x => (evaluatorFramesIn W away fresh roots (n + 1)).expr cells env x safe)
    cases e <;> simp only [rhs] <;> try exact site _
    case binary op a b =>
      exact (eval a).bind fun x hx => (eval b).bind fun y hy =>
        reachFrame_applyBinary away framed op x y hx hy

theorem arguments_frame {next : Nat → Call W}
    (framed : ∀ k, CallFramed G r R cells A (next k))
    (fuel : Nat) (env : Env) (safe : Env.Safe A env) (es : List Expr) :
    ReachFrame G r R cells A (fun vs => ∀ v ∈ vs, SafeVal A v) (arguments next fuel env es) := by
  have stock := evaluatorFramesIn W away fresh roots
  induction fuel generalizing es with
  | zero => exact reachFrame_fuel
  | succ n ih =>
    cases es with
    | nil => exact reachFrame_pure r R cells A [] (by simp)
    | cons e es =>
      unfold arguments
      generalize e.argument = arg
      obtain ⟨spread, operand⟩ := arg
      apply (rhs_frame_of_calls away fresh roots framed n env safe operand).bind
      intro v hv
      have expand : ReachFrame G r R cells A (fun vs => ∀ x ∈ vs, SafeVal A x)
          (if spread then iteratorValues n (callFn n) v else pure [v] : M W (List Val)) := by
        cases spread
        · exact reachFrame_pure r R cells A [v] (by simpa using hv)
        · exact iteratorValues_reachFrame away (callFn n) ((stock n).call cells)
            (roots _) (roots _) roots (roots _) n v hv
      cases spread <;> apply expand.bind <;> intro vs hs <;>
        exact (ih es).bind fun rest hr =>
          reachFrame_pure r R cells A (vs ++ rest) fun x h =>
            (List.mem_append.mp h).elim (hs x) (hr x)

/-- The outer call and its argument calls use their own remaining fuel. -/
theorem statement_frame {next : Nat → Call W} (framed : ∀ k, CallFramed G r R cells A (next k))
    (fuel : Nat) (env : Env) (safe : Env.Safe A env) (st : CoreJS.Stmt) :
    ReachFrame G r R cells A (FlowSafe A) (statement next fuel env st) := by
  have stock := evaluatorFramesIn W away fresh roots
  unfold statement
  split
  · rename_i e
    split
    · rename_i n
      have original := site_frame (framed n)
        (fun e => (stock n).expr cells env e safe)
        (fun es => (stock n).args cells env es safe)
        (reachFrame_getProp away (callFn n) ((stock n).call cells) (roots _) (roots _) roots)
        (fun e => (stock (n + 1)).expr cells env e safe)
      have site : ReachFrame G r R cells A (SafeVal A) (returned next n env e) := by
        cases e <;> simp only [returned] <;> try exact original _
        case call f es =>
          exact ((stock n).expr cells env f safe).bind fun v hv =>
            (arguments_frame away fresh roots framed n env safe es).bind fun vs hs =>
              framed n v .undef vs hv (fun _ hn => by cases hn) hs
      simp only [← bind_pure_comp]
      exact site.bind fun v hv => reachFrame_pure r R cells A (Flow.ret v) (FlowSafe.ret hv)
    · exact (stock _).stmt cells env _ safe
  · exact (stock _).stmt cells env _ safe

theorem body_frame {next : Nat → Call W} (framed : ∀ k, CallFramed G r R cells A (next k))
    (fuel : Nat) (env : Env) (safe : Env.Safe A env) (ss : List CoreJS.Stmt) :
    ReachFrame G r R cells A (FlowSafe A) (body next fuel env ss) := by
  induction fuel generalizing ss with
  | zero => exact reachFrame_fuel
  | succ n ih =>
    cases ss with
    | nil => exact reachFrame_pure r R cells A Flow.normal (FlowSafe.normal A)
    | cons st rest =>
      simp only [body, continueBody]
      apply (statement_frame away fresh roots framed n env safe st).bind
      intro flow h
      cases flow <;> first | exact ih rest | exact reachFrame_pure _ _ _ _ _ h

theorem guarded_frame {next : Nat → Call W}
    (framed : ∀ k, CallFramed G r R cells A (next k))
    (fuel : Nat) (env : Env) (safe : Env.Safe A env) (ss : List CoreJS.Stmt) :
    ReachFrame G r R cells A (FlowSafe A) (guarded next fuel env ss) := by
  have stock := evaluatorFramesIn W away fresh roots
  unfold guarded
  split
  · rename_i block param handler rest
    split
    · rename_i n
      have proto (k : FuncKind) : A (.obj k.instanceProto) := by cases k <;> exact roots _
      have root (fn : Func) : A (.obj fn.intrinsicProto) := by
        unfold Func.intrinsicProto
        cases fn.kind <;> exact roots _
      have run : ReachFrame G r R cells A (FlowSafe A)
          (enterBlock env block >>= fun e => body next n e block) :=
        (reachFrame_enterBlock away (fun a h => (fresh a h).2) proto root
          (fun o ho => reachFrame_alloc o ho (fun a h => (fresh a h).1)) env safe block).bind
          fun e he => body_frame away fresh roots framed n e he block
      unfold resume continueBody
      apply ReachFrame.bind (P := FlowSafe A)
      · apply run.attempt.bind
        intro result hr
        cases result with
        | ok flow => exact reachFrame_pure r R cells A flow hr
        | error v =>
          simp only [reply]
          cases param with
          | none => exact (stock _).stmt cells env handler safe
          | some x =>
            have binding : ∀ p ∈ [(x, { value := some v, mutable := true : CoreJS.Binding })],
                ∀ node ∈ p.2.nodes, A node := by
              intro p hp node hn
              rcases List.mem_singleton.mp hp with rfl
              exact hr node (by simpa [CoreJS.Binding.nodes] using hn)
            exact (reachFrame_declare away (fun a h => (fresh a h).2) env _ safe binding).bind
              fun e he => (stock _).stmt cells e handler he
      · intro flow h
        cases flow <;> first | exact (stock _).stmts cells env rest safe | exact reachFrame_pure _ _ _ _ _ h
    · exact (stock _).stmts cells env _ safe
  · exact body_frame away fresh roots framed fuel env safe ss

/-- Apply the ordinary entry and return rules to the selected body. -/
theorem local_frame {next : Nat → Call W} (framed : ∀ k, CallFramed G r R cells A (next k))
    (n : Nat) (f : Func) (closed : Env) (this : Val) (args : List Val)
    (safe : Env.Safe A closed) (ht : SafeVal A this) (ha : ∀ v ∈ args, SafeVal A v) :
    ReachFrame G r R cells A (SafeVal A)
      (ordinaryCallBody (m := M W) (fun x => x)
        (if f.kind = .normal then guarded next n else execStmts n) f closed this args) := by
  have proto (k : FuncKind) : A (.obj k.instanceProto) := by cases k <;> exact roots _
  have root (fn : Func) : A (.obj fn.intrinsicProto) := by
    unfold Func.intrinsicProto
    cases fn.kind <;> exact roots _
  apply (reachFrame_enterFunction away (fun a h => (fresh a h).2) proto root (roots _)
    (fun o ho => reachFrame_alloc o ho (fun a h => (fresh a h).1))
    f closed safe this ht args ha .undef (fun _ h => by cases h)).bind
  intro env henv
  have selected : ReachFrame G r R cells A (FlowSafe A)
      ((if f.kind = .normal then guarded next n else execStmts n) env f.body) := by
    split
    · exact guarded_frame away fresh roots framed n env henv f.body
    · exact (evaluatorFramesIn W away fresh roots n).stmts cells env f.body henv
  apply selected.bind
  intro flow hs
  cases flow
  case ret v => exact reachFrame_pure r R cells A v (hs v rfl)
  all_goals exact reachFrame_pure r R cells A Val.undef (fun _ h => by cases h)

variable {p : CallableReceiver.Plan} {tree : ModuleFiles.Readback}

/-- Only an object call on the intrinsic with an object receiver and a view
can take the source read. Other object calls retain ordinary dispatch. -/
theorem route_frame (source : Option (View p tree)) (n : Nat) {next : Nat → Call W}
    (framed : ∀ k, CallFramed G r R cells A (next k)) :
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
    (fun f => if f.kind = .normal then guarded next n else execStmts n)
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
      apply route_frame away fresh roots
      intro k
      split
      · exact ih k (by omega)
      · exact (evaluatorFramesIn W away fresh roots k).call cells

end EsmSplit.Approaches.Operations.RecursiveSource

end

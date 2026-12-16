module

public import EsmSplit.CoreJS.ConstructDispatchFrame
public import EsmSplit.CoreJS.MachineActivationSafe
public import EsmSplit.CoreJS.Request.Dispatch

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- Call and Construct reenter through the same host protocol. Prove their
frames with no supplied roots: a request can then supply any accessible
capture cells without changing the graph envelope. -/
structure InvocationFrames (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (A : HeapNode → Prop) (n : Nat) : Prop where
  calls : CallFramed G r R [] A (call n : Call W)
  creates : ∀ target callee args, SafeVal A target → SafeVal A callee → (∀ a ∈ args, SafeVal A a) →
    ReachFrame G r R [] A (SafeVal A) (construct n target callee args : M W Val)
  conversation : ConversationFramed G r R A (converse (W := W) n)

/-- The host may retain a callback or continue after a throw. Reentry
uses the previous fuel bound even for a newly supplied capture list. -/
theorem converse_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) {n : Nat}
    (prev : InvocationFrames W G r R A n) :
    ConversationFramed G r R A (converse (W := W) (n+1)) := by
  intro code inner told roots
  unfold converse
  apply conversationStep_reachFrame
  · intro req _
    exact perform_reachFrame away outside intrinsic (call n) (fun f args => construct n f f args)
      code (fun f this args hf ht ha => (prev.calls f this args hf ht ha).withCells (by simp))
      (fun f args hf ha => (prev.creates f f args hf hf ha).withCells (by simp)) req
  · exact fun next => prev.conversation code inner next roots

/-- [Await](https://tc39.es/ecma262/#await) stores the suspended frames
and the promise in a handler. Lookup can only recover nodes already
reachable from the callee, even if a different callback handed it out. -/
private theorem continuation_frame (away : Away r R A) (v : Val) (hv : SafeVal A v) :
    ReachFrame G r R cells A (fun saved => ∀ k p b, saved = some (k, p, b) →
      ∀ node ∈ (Code.awaitContinuation k p b).nodes, A node) (continuation? v : M W _) := by
  cases v
  case obj a =>
    have ha := safeVal_obj.1 hv
    constructor
    · intro s H C _ _
      have excluded : a.region ≠ r := away.region _ ha
      have same : (s.put r H C).objAt a = s.objAt a := by rw [State.objAt_put, ite_eq_right excluded]
      simp only [continuation?, M.bind_apply, getState, same]
      cases (s.objAt a).bind (·.code) with
      | none => rfl
      | some code => cases code <;> rfl
    · intro s _ _
      simp only [continuation?, M.bind_apply, getState]
      cases (s.objAt a).bind (·.code) with
      | none => exact Preserves.refl _ _ _
      | some code => cases code <;> exact Preserves.refl _ _ _
    · intro s hs _
      simp only [continuation?, M.bind_apply, getState]
      cases found : s.objAt a with
      | none => exact ⟨by simp, hs⟩
      | some o =>
        simp only [Option.bind_some]
        cases hit : o.code with
        | none => exact ⟨by simp, hs⟩
        | some code =>
          have safe := objectCode_safe (fun n hn => hs.closed _ _ ha (.obj found hn)) hit
          cases code
          case awaitContinuation => exact ⟨by intro k p b eq; cases eq; exact safe, hs⟩
          all_goals exact ⟨by simp, hs⟩
  all_goals exact reachFrame_pure r R cells A none (by simp)

/-- The runner obligation at a fresh function boundary, for any
statement list. Both ordinary and async calls start with an empty stack. -/
@[expose] def StatementRunsFramed (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (cells : List (Option Addr)) (A : HeapNode → Prop) (run : Config → M W Ret) : Prop :=
  ∀ env ss, Env.Safe A env → ReachFrame G r R cells A (ActivationSafe A) (run (.stmts env ss, []))

/-- Async completion and suspension consume the safety proof for the
same configuration that the activation runs. -/
@[expose] def ActivationFramed (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (cells : List (Option Addr)) (A : HeapNode → Prop) (call : Call W) (run : Config → M W Ret) : Prop :=
  ∀ promise c, A (.obj promise) → ReachFrame G r R cells A (ActivationSafe A) (run c) →
    ReachFrame G r R cells A (SafeVal A) (asyncActivation call run promise c)

private theorem StatementRunsFramed.flow {run : Config → M W Ret}
    (stmts : StatementRunsFramed G r R cells A run) (env : Env) (ss : List Stmt) (he : Env.Safe A env) :
    ReachFrame G r R cells A (fun flow => ∀ v, flow = .ret v → SafeVal A v)
      (run (.stmts env ss, []) >>= Ret.flow?) := by
  apply (stmts env ss he).bind
  intro result allowed
  cases result
  case flow flow => exact reachFrame_pure r R cells A flow allowed
  all_goals exact reachFrame_unknown r R cells A _ _

private theorem enter_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cell : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (f : Func) (closed : Env) (this : Val) (args : List Val) (target : Val)
    (safe : Env.Safe A closed) (ht : SafeVal A this) (ha : ∀ a ∈ args, SafeVal A a) (hn : SafeVal A target) :
    ReachFrame G r R cells A (Env.Safe A) (enterFunction f closed this args target : M W Env) :=
  reachFrame_enterFunction away cell (fun kind => by cases kind <;> exact intrinsic _)
    (fun fn => by unfold Func.intrinsicProto; cases fn.kind <;> exact intrinsic _)
    (intrinsic _) (fun o h => reachFrame_alloc o h outside) f closed safe this ht args ha target hn

/-- [OrdinaryCallEvaluateBody](https://tc39.es/ecma262/#sec-ordinarycallevaluatebody)
in the machine subset. Both paths share function entry and the same statement
run. An async call allocates its promise before entry, so even an entry
throw rejects that promise. Only async calls can consume a pause. -/
theorem suspendingLocalCall_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cell : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    {call : Call W} {run : Config → M W Ret}
    (stmts : StatementRunsFramed G r R cells A run)
    (activate : ActivationFramed G r R cells A call run)
    (f : Func) (closed : Env) (this : Val) (args : List Val)
    (safe : Env.Safe A closed) (ht : SafeVal A this) (ha : ∀ a ∈ args, SafeVal A a) :
    ReachFrame G r R cells A (SafeVal A) (suspendingLocalCall call run f closed this args) := by
  have enter : ReachFrame G r R cells A (Env.Safe A) (enterFunction f closed this args : M W Env) :=
    enter_reachFrame away outside cell intrinsic f closed this args .undef safe ht ha (by simp [SafeVal, Val.nodes])
  unfold suspendingLocalCall
  split
  · apply (AsyncPrefix.allocate_reachFrame promiseProto (intrinsic _) outside).bind
    intro promise hp
    apply enter.attempt.bind
    intro outcome allowed
    cases outcome with
    | error reason => exact AsyncPrefix.settle_reachFrame away hp allowed true
    | ok env => exact activate promise _ hp (stmts env f.body allowed)
  · apply ordinaryCallBody_reachFrame enter
    exact fun env he => stmts.flow env f.body he

/-- Dispatch through the machine's actual conversation runner. A saved
activation resumes with the first argument (or undefined); other callees
share the ordinary dispatch law with the evaluator. -/
theorem dispatch_reachFrame (away : Away r R A)
    (errors : NativeErrorsFramed W G r R cells A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (n : Nat)
    (conversation : ConversationFramed G r R A (converse (W := W) n))
    (localBody : ∀ f closed this args, Env.Safe A closed → SafeVal A this →
      (∀ a ∈ args, SafeVal A a) →
      ReachFrame G r R cells A (SafeVal A) (suspendingLocalCall (call n) (run n) f closed this args : M W Val))
    (resume : ∀ k p b v, (∀ node ∈ (Code.awaitContinuation k p b).nodes, A node) → SafeVal A v →
      ReachFrame G r R cells A (SafeVal A)
        (asyncActivation (call n) (run n) p (if b then .raise v else .ret (.val v), k) : M W Val)) :
    CallFramed G r R cells A (dispatch (call n) (run n) (converse n) : Call W) := by
  intro callee this args hc ht ha
  unfold dispatch
  apply (continuation_frame away callee hc).bind
  intro saved safe
  match saved with
  | some (k, p, b) =>
    apply resume k p b _ (safe k p b rfl)
    cases args with
    | nil => simp [SafeVal, Val.nodes]
    | cons v vs => exact ha v (by simp)
  | none =>
    exact dispatchCall_reachFrame away errors (intrinsic _) (intrinsic _) (intrinsic _) outside
      conversation _ localBody callee this args hc ht ha

/-- [Call](https://tc39.es/ecma262/#sec-call) at the successor bound:
the reflected and primitive operations use the preceding call frame.
Ordinary dispatch also uses the preceding conversation. -/
private theorem call_succ (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) {n : Nat}
    (prev : InvocationFrames W G r R A n)
    (regular : CallFramed G r R [] A (dispatch (call n) (run n) (converse n) : Call W)) :
    CallFramed G r R [] A (call (n+1) : Call W) := by
  intro callee this args hc ht ha
  have errors : NativeErrorsFramed W G r R [] A := nativeErrorsFramed outside intrinsic
  have head : SafeVal A (args.headD .undef) := by
    cases args with
    | nil => simp [SafeVal, Val.nodes]
    | cons v vs => exact ha v (by simp)
  have primitive := reachFrame_prim away (call n) prev.calls outside
    (intrinsic _) (intrinsic _) (intrinsic _) intrinsic
  unfold call
  split <;> simp_all only [Nat.succ.injEq, Nat.succ_ne_zero] <;> subst_vars
  all_goals first
    | exact reachFrame_reflectedSetWith away (call _) errors prev.calls _ ha
    | exact reachFrame_reflectedGetWith away (call _) errors prev.calls _ ha
    | exact primitive _ _ ha
    | exact reachFrame_withArgumentsTag away (call _) prev.calls _ _ ht _
        (reachFrame_withKeyReflection away errors (intrinsic _) outside (call _) prev.calls _ _ head _
          (regular _ _ _ hc ht ha))
    | exact regular _ _ _ hc ht ha

/-- Safety of all invocation bounds available to a smaller run. The
machine can perform several steps before reentering dispatch. -/
@[expose] def InvocationsThrough (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (A : HeapNode → Prop) (n : Nat) : Prop :=
  ∀ k, k ≤ n → InvocationFrames W G r R A k

/-- [Construct](https://tc39.es/ecma262/#sec-construct) uses the same
statement runner as ordinary calls. Field evaluation needs only state
safety; argument evaluation also passes values to a smaller parent call. -/
theorem invocationFrames (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (cell : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (stmts : ∀ n, InvocationsThrough W G r R A n → StatementRunsFramed G r R [] A (run (W := W) n))
    (activate : ∀ n, InvocationsThrough W G r R A n → ActivationFramed G r R [] A (call (W := W) n) (run n))
    (resume : ∀ n, InvocationsThrough W G r R A n → ∀ k p b v,
      (∀ node ∈ (Code.awaitContinuation k p b).nodes, A node) → SafeVal A v →
      ReachFrame G r R [] A (SafeVal A)
        (asyncActivation (call n) (run n) p (if b then .raise v else .ret (.val v), k) : M W Val))
    (fields : ∀ n, InvocationsThrough W G r R A n → ∀ env a fs, Env.Safe A env → A (.obj a) →
      ReachFrame G r R [] A (fun _ => True) (run n (.fields env a fs, []) : M W Ret))
    (arguments : ∀ n, InvocationsThrough W G r R A n → ∀ env es, Env.Safe A env →
      ReachFrame G r R [] A (fun result => ∀ vs, result = .vals vs → ∀ v ∈ vs, SafeVal A v)
        (run n (.args env es, []) : M W Ret))
    (fuel : Nat) : InvocationFrames W G r R A fuel := by
  induction fuel using Nat.strongRecOn with
  | ind fuel ih =>
  cases fuel with
  | zero =>
    constructor
    · intro _ _ _ _ _ _
      exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
    · intro _ _ _ _ _ _
      exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
    · intro _ _ _ _
      exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
  | succ n =>
    have lower : InvocationsThrough W G r R A n := fun k hk => ih k (Nat.lt_succ_of_le hk)
    have prev := lower n (Nat.le_refl n)
    have errors : NativeErrorsFramed W G r R [] A := nativeErrorsFramed outside intrinsic
    refine ⟨call_succ away outside intrinsic prev ?_, ?_, converse_reachFrame away outside intrinsic prev⟩
    · exact dispatch_reachFrame away errors outside intrinsic n prev.conversation
        (suspendingLocalCall_reachFrame away outside cell intrinsic (stmts n lower) (activate n lower))
        (resume n lower)
    intro target callee args ht hc ha
    simp only [construct]
    refine dispatchConstruct_reachFrame away errors (intrinsic _) (intrinsic _)
      (fun k => by cases k <;> exact intrinsic _) (intrinsic _) intrinsic (intrinsic _)
      (fun o h => reachFrame_alloc o h outside) prev.calls prev.conversation ?_
      (enter_reachFrame away outside cell intrinsic) (stmts n lower).flow ?_ prev.creates
      target callee args ht hc ha
    · intro env a fs he hs
      apply (fields n lower env a fs he hs).bind
      intro result _
      cases result
      case unit => exact reachFrame_pure r R [] A () trivial
      all_goals exact reachFrame_unknown r R [] A _ _
    · intro env es he
      apply (arguments n lower env es he).bind
      intro result safe
      cases result
      case vals vs => exact reachFrame_pure r R [] A vs (safe vs rfl)
      all_goals exact reachFrame_unknown r R [] A _ _

end CoreJS.Machine

end

module

public import EsmSplit.CoreJS.MachineContinuationFrame
public import EsmSplit.CoreJS.MachineConversationFrame

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- Values consumed by either a local body or a constructor. Both use
flow; constructors also use argument lists and async calls use pauses. -/
def InvocationResultSafe (A : HeapNode → Prop) (out : Ret) : Prop :=
  ConstructorResultSafe A out ∧ ActivationInputSafe A out

/-- Entry points into run needed by the other three members of the
machine recursion. A resumed activation may have a nonempty stack. -/
structure InvocationRuns (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (cells : List (Option Addr)) (A : HeapNode → Prop) (n : Nat) : Prop where
  fields : ∀ env a fs, Env.Safe A env → A (.obj a) →
    ReachFrame G r R cells A (fun _ => True) (run (W := W) n (.fields env a fs, []))
  body : ∀ env ss, Env.Safe A env →
    ReachFrame G r R cells A (InvocationResultSafe A) (run (W := W) n (.stmts env ss, []))
  arguments : ∀ env es, Env.Safe A env →
    ReachFrame G r R cells A (ConstructorResultSafe A) (run (W := W) n (.args env es, []))
  fulfill : ∀ stack v, SavedRoots A stack → SafeVal A v →
    ReachFrame G r R cells A (ActivationInputSafe A) (run (W := W) n (.ret (.val v), stack))
  reject : ∀ stack v, SavedRoots A stack → SafeVal A v →
    ReachFrame G r R cells A (ActivationInputSafe A) (run (W := W) n (.raise v, stack))

structure InvocationsFramed (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (A : HeapNode → Prop) (n : Nat) : Prop extends ReentryFramed W G r R A n where
  calls : ∀ inner, (∀ a, some a ∈ inner → A (.cell a)) →
    CallFramed G r R inner A (call (W := W) n)

private theorem projectBody {P : Ret → Prop} {m : M W Ret}
    (body : ReachFrame G r R cells A (InvocationResultSafe A) m)
    (pick : ∀ out, InvocationResultSafe A out → P out) :
    ReachFrame G r R cells A P m := by
  refine ⟨body.replace, body.preserves, ?_⟩
  intro s access runs
  have result := body.accessible s access runs
  cases eq : m s <;> rw [eq] at result <;> simp only [Res.Accessible] at result ⊢
  case ok out _ => exact ⟨pick out result.1, result.2⟩
  all_goals exact result

theorem invocations_zero : InvocationsFramed W G r R A 0 := by
  refine ⟨reentry_zero, ?_⟩
  intro inner roots callee this args hc ht ha
  exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial

/-- Calls, construction and world requests each run at the smaller fuel
when reached through another invocation. Only run frames are external. -/
theorem invocations_succ (n : Nat) (prev : InvocationsFramed W G r R A n)
    (away : Away r R A) (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cell : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (execute : ∀ inner, (∀ a, some a ∈ inner → A (.cell a)) →
      InvocationRuns W G r R inner A n) :
    InvocationsFramed W G r R A (n + 1) := by
  have instanceRoot (k : FuncKind) : A (.obj k.instanceProto) := by
    cases k <;> exact intrinsic _
  have functionRoot (f : Func) : A (.obj f.intrinsicProto) := by
    unfold Func.intrinsicProto
    cases f.kind <;> exact intrinsic _
  have errors (inner) : NativeErrorsFramed W G r R inner A := nativeErrorsFramed objects intrinsic
  constructor
  · refine reentry_succ n prev.toReentryFramed away (intrinsic _) (intrinsic _) ?_
      (intrinsic _) intrinsic (intrinsic _) objects cell instanceRoot functionRoot errors prev.calls
      (fun inner roots => (execute inner roots).fields) ?_
      (fun inner roots => (execute inner roots).arguments)
    · intro k; cases k <;> exact intrinsic _
    · intro inner roots env ss he
      exact projectBody ((execute inner roots).body env ss he) fun _ ok => ok.1
  · intro inner roots
    have smaller := prev.calls inner roots
    have exec := execute inner roots
    apply call_frame n _ (errors inner) (intrinsic _) (intrinsic _) intrinsic prev.conversation
    refine ⟨away, objects, cell, instanceRoot, functionRoot, intrinsic _, intrinsic _, intrinsic _,
      smaller, ?_, ?_, exec.fulfill, exec.reject⟩
    · exact AsyncPrefix.resolveObject_reachFrame away (errors inner) smaller
        (reachFrame_prim away (call n) smaller objects (intrinsic _) (intrinsic _) (intrinsic _) intrinsic)
    · intro env ss he
      exact projectBody (exec.body env ss he) fun _ ok => ok.2

/-- A run proof may itself use the call, constructor and conversation
frames at its own bound. The successor invocation consumes one more step. -/
theorem invocations_of_runs (fuel : Nat) (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (cell : ∀ a : Addr, Runs G r a.region → A (.cell a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (execute : ∀ k < fuel, InvocationsFramed W G r R A k →
      ∀ inner, (∀ a, some a ∈ inner → A (.cell a)) → InvocationRuns W G r R inner A k) :
    InvocationsFramed W G r R A fuel := by
  induction fuel with
  | zero => exact invocations_zero
  | succ n ih =>
    have prev := ih (fun k hk => execute k (by omega))
    exact invocations_succ n prev away objects cell intrinsic (execute n (by omega) prev)

end CoreJS.Machine

end

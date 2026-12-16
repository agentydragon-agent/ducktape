module

public import EsmSplit.CoreJS.MachineAsyncFrame
public import EsmSplit.CoreJS.MachineConversationFrame

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}

/-- A fresh body starts in a safe environment. The two continuations
of [Await](https://tc39.es/ecma262/#sec-await) instead deliver a value
or throw a reason to the saved frames. -/
inductive ActivationEntry (A : HeapNode → Prop) : Control → Prop where
  | body {env : Env} {ss : List Stmt} (safe : Env.Safe A env) : ActivationEntry A (.stmts env ss)
  | fulfill {v : Val} (safe : SafeVal A v) : ActivationEntry A (.ret (.val v))
  | reject {v : Val} (safe : SafeVal A v) : ActivationEntry A (.raise v)

/-- Shared lower-bound obligation for local bodies and saved activations.
A pause must return both a safe operand and safe continuation frames. -/
abbrev ActivationRuns (W : World) (G : Nat → Prop) (r : Nat) (R : Addr → Prop)
    (A : HeapNode → Prop) (n : Nat) :=
  ∀ c (k : List Frame), ActivationEntry A c → (∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node) →
    ReachFrame G r R [] A (ActivationSafe A) (run n (c, k) : M W Ret)

/-- Discharge the resume premise of invocationFrames at the lower fuel
bound. The handler's own edges supply both the promise and the stack;
the delivered value need not originate in the saved activation. -/
theorem resume_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (lower : ∀ n, InvocationFrames W G r R A n → ActivationRuns W G r R A n)
    (n : Nat) (prev : InvocationFrames W G r R A n)
    (k : List Frame) (p : Addr) (b : Bool) (v : Val)
    (saved : ∀ node ∈ (Code.awaitContinuation k p b).nodes, A node) (safe : SafeVal A v) :
    ReachFrame G r R [] A (SafeVal A)
      (asyncActivation (call n) (run n) p (if b then .raise v else .ret (.val v), k) : M W Val) := by
  have hp := saved (.obj p) (by simp [Code.nodes])
  have hk : ∀ node ∈ k.flatMap CoreJS.Frame.nodes, A node :=
    fun node mem => saved node (by simp [Code.nodes, mem])
  have framed := AsyncPrefix.resolveObject_reachFrame away (nativeErrorsFramed outside intrinsic)
    prev.calls (reachFrame_prim away (call n) prev.calls outside (intrinsic _) (intrinsic _) (intrinsic _) intrinsic)
  apply asyncActivation_reachFrame away outside (intrinsic _) (intrinsic _) prev.calls framed hp
  refine lower n prev _ _ ?_ hk
  split
  · exact .reject safe
  · exact .fulfill safe

end CoreJS.Machine

end

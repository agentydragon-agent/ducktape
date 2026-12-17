module

public import EsmSplit.CoreJS.MachineOpaqueFrame
public import EsmSplit.CoreJS.Request.ConversationFrame
public import EsmSplit.CoreJS.Request.Dispatch

@[expose] public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- The world chooses requests; only requests it can issue need frames.
Each reply, including a reported exception, uses one round of fuel. -/
theorem converse_frame (code n : Nat)
    (requests : ∀ k < n, ∀ req, (∃ msg state, (W.talk msg state).1 = req) →
      ReachFrame G r R cells A (fun _ => True)
        (perform (call k) (fun f args => construct k f f args) code cells req : M W Told))
    (told : Told) : ReachFrame G r R cells A (SafeVal A) (converse n code cells told : M W Val) := by
  induction n generalizing told with
  | zero => exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
  | succ n ih =>
    rw [converse]
    refine conversationStep_reachFrame _ _ told ?_ ?_
    · rintro req ⟨state, issued⟩
      exact requests n (by omega) req ⟨told, state, issued⟩
    · exact fun next => ih (fun k hk req possible => requests k (by omega) req possible) next

/-- Requests run with the callee's captures. A constructor request uses
the requested function as its own newTarget. -/
theorem conversation_frame (n : Nat) (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩))
    (calls : ∀ k < n, ∀ inner, (∀ a, some a ∈ inner → A (.cell a)) →
      CallFramed G r R inner A (call (W := W) k))
    (constructors : ∀ k < n, ∀ inner, (∀ a, some a ∈ inner → A (.cell a)) →
      ∀ f args, SafeVal A f → (∀ v ∈ args, SafeVal A v) →
        ReachFrame G r R inner A (SafeVal A) (construct (W := W) k f f args)) :
    ConversationFramed G r R A (converse (W := W) n) := by
  intro code inner told roots
  apply converse_frame code n _ told
  intro k hk req _
  exact perform_reachFrame away outside intrinsic (call k) (fun f args => construct k f f args)
    code (calls k hk inner roots) (constructors k hk inner roots) req

end CoreJS.Machine

end

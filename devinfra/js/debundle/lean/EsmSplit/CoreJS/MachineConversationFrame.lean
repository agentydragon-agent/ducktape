module

public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.Request.Dispatch

public section

namespace CoreJS.Machine

/-- The host may issue any request, retain a callback, or continue after
a throw. Only reentry through a call or construction needs a smaller-fuel
machine frame. The same envelope covers all replies and thrown handles. -/
theorem converse_reachFrame {W : World} {G : Nat → Prop} {r R cells A}
    (away : Away r R A) (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (code n : Nat)
    (calls : ∀ k < n, CallFramed G r R cells A (call k : Call W))
    (creates : ∀ k < n, ∀ f args, SafeVal A f → (∀ a ∈ args, SafeVal A a) →
      ReachFrame G r R cells A (SafeVal A) (construct k f f args : M W Val))
    (told : Told) :
    ReachFrame G r R cells A (SafeVal A) (converse n code cells told : M W Val) := by
  induction n generalizing told with
  | zero => exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
  | succ n ih =>
    unfold converse
    apply conversationStep_reachFrame
    · intro req _
      exact perform_reachFrame away outside intrinsic (call n) (fun f args => construct n f f args)
        code (calls n (by omega)) (creates n (by omega)) req
    · exact ih (fun k hk => calls k (by omega)) (fun k hk => creates k (by omega))

end CoreJS.Machine

end

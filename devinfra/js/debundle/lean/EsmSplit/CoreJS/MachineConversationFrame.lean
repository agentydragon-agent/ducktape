module

public import EsmSplit.CoreJS.CallDispatchFrame
public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.Request.Dispatch

public section

namespace CoreJS.Machine

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
  {cells : List (Option Addr)} {A : HeapNode → Prop}

/-- Requests can reenter the machine under the opaque callee's captures.
The host can retain a callback or continue the conversation after a throw. -/
theorem converse_reachFrame (away : Away r R A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (n : Nat)
    (calls : ∀ k < n, ∀ roots, CallFramed G r R roots A (call k : Call W))
    (creates : ∀ k < n, ∀ roots f args, SafeVal A f → (∀ a ∈ args, SafeVal A a) →
      ReachFrame G r R roots A (SafeVal A) (construct k f f args : M W Val)) :
    ConversationFramed G r R A (converse (W := W) n) := by
  induction n with
  | zero =>
    intro code inner told _
    exact ReachFrame.of_frames (frames_outOfFuel r R) fun _ _ _ => trivial
  | succ n ih =>
    intro code inner told roots
    unfold converse
    apply conversationStep_reachFrame
    · intro req _
      exact perform_reachFrame away outside intrinsic (call n) (fun f args => construct n f f args)
        code (calls n (by omega) inner) (creates n (by omega) inner) req
    · intro next
      exact ih (fun k hk => calls k (by omega)) (fun k hk => creates k (by omega)) code inner next roots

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

/-- Dispatch through the machine's actual conversation runner. A saved
activation resumes with the first argument (or undefined); other callees
share the ordinary dispatch law with the evaluator. -/
theorem dispatch_reachFrame (away : Away r R A)
    (errors : NativeErrorsFramed W G r R cells A)
    (outside : ∀ a : Addr, Runs G r a.region → A (.obj a))
    (intrinsic : ∀ i, A (.obj ⟨0, i⟩)) (n : Nat)
    (calls : ∀ k < n, ∀ roots, CallFramed G r R roots A (call k : Call W))
    (creates : ∀ k < n, ∀ roots f args, SafeVal A f → (∀ a ∈ args, SafeVal A a) →
      ReachFrame G r R roots A (SafeVal A) (construct k f f args : M W Val))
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
      (converse_reachFrame away outside intrinsic n calls creates) _ localBody callee this args hc ht ha

end CoreJS.Machine

end

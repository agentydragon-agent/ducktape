module

public import EsmSplit.CoreJS.CallIsolation
public import EsmSplit.CoreJS.MachineUnwindFrame
public import EsmSplit.CoreJS.PrivateReplay

@[expose] public section

namespace CoreJS.Machine

abbrev OutsideRow (r : Nat) := Unprotected r (fun _ => False)

private theorem outside_iff (r : Nat) (node : HeapNode) :
    CallIsolation.outside r node = true ↔ OutsideRow r node := by
  cases node <;> simp [CallIsolation.outside, HeapNode.addr, OutsideRow, Unprotected]

/-- Keep the frame itself: its preservation law also transports allocation of
a public result cell through a reentrant call. -/
theorem isolatedCallFrame {W : World} {s : State W} {a : Addr}
    {roots : List (Option Addr)} {callee : Val} {args : List Val} {n : Nat}
    (ok : CallIsolation.isolated s a roots callee args)
    (framed : MachineFramed W (fun _ => True) a.region (fun _ => False) (OutsideRow a.region) n) :
    let m := call (W := W) n callee .undef args
    FramesAt a.region (fun _ => False) m s ∧
    (m s).Accessible roots (OutsideRow a.region) (SafeVal (OutsideRow a.region)) := by
  simp only [CallIsolation.isolated, Bool.and_eq_true, bne_iff_ne, List.all_eq_true, outside_iff] at ok
  obtain ⟨⟨⟨⟨_, region⟩, access⟩, fn⟩, arguments⟩ := ok
  have closed := accessOk_sound access
  simp only [outside_iff] at closed
  have f := framed.calls roots closed.supplied callee .undef args fn (by simp [SafeVal, Val.nodes]) arguments
  exact ⟨f.framesAt s closed ⟨region, trivial⟩, f.accessible s closed ⟨region, trivial⟩⟩

/-- A full dispatch may reenter through a host request. The frame at the
dispatch budget covers those calls as well as the returned or thrown value;
the job checkpoint is a separate computation. -/
theorem isolatedCall_of_enter_resume {W : World} {s : State W} {a : Addr}
    {roots : List (Option Addr)} {callee : Val} {args : List Val}
    (ok : CallIsolation.isolated s a roots callee args) (n : Nat)
    (entry : ∀ k < n, MachineFramed W (fun _ => True) a.region (fun _ => False) (OutsideRow a.region) k →
      ∀ inner, (∀ b, some b ∈ inner → OutsideRow a.region (.cell b)) →
      ∀ control, ControlSafe (OutsideRow a.region) control →
        (∀ out, control ≠ .ret out) → (∀ v, control ≠ .raise v) →
        ReachFrame (fun _ => True) a.region (fun _ => False) inner (OutsideRow a.region)
          (ConfigSafe (OutsideRow a.region)) (enter (hooks W k) control))
    (resumeFrame : ∀ k < n, MachineFramed W (fun _ => True) a.region (fun _ => False) (OutsideRow a.region) k →
      ∀ inner, (∀ b, some b ∈ inner → OutsideRow a.region (.cell b)) →
      ∀ out f, ResultSafe (OutsideRow a.region) out → (∀ b ∈ CoreJS.Frame.nodes f, OutsideRow a.region b) →
        ReachFrame (fun _ => True) a.region (fun _ => False) inner (OutsideRow a.region)
          (ConfigSafe (OutsideRow a.region)) (resume (hooks W k) out f))
    (value : Val) :
    let m := call (W := W) n callee .undef args
    m (s.assign a value) = PrivateFrame.replay a value (m s) ∧
    (m s).Accessible roots (OutsideRow a.region) (SafeVal (OutsideRow a.region)) ∧
    (m s).StateOutcome (fun t => t.cellAt a = s.cellAt a) := by
  have nz : a.region ≠ 0 := by
    simp only [CallIsolation.isolated, Bool.and_eq_true, bne_iff_ne] at ok
    exact ok.1.1.1.1
  have framed := machineFrames_of_enter_resume n (unprotected_away a.region (fun _ => False))
    (fun _ h => h.1) (fun _ h => ⟨h.1, id⟩) (fun _ => Ne.symm nz) entry resumeFrame
  obtain ⟨frame, access⟩ := isolatedCallFrame ok framed
  obtain ⟨same, keep⟩ := frame.replayAssign a value
  exact ⟨same, access, keep⟩

end CoreJS.Machine

end

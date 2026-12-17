module

public import Operations.MachinePrivateObservation
public import EsmSplit.CoreJS.CheckedQueue
public import EsmSplit.CoreJS.StateMatch

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachinePrivate

open CoreJS CoreJS.Machine MachineSites

variable {w : World} {n : Nat} {hidden : Addr} {a b : Cut w n .lexical}
  {p q : Program} {d : Display}

/-- A successful suffix can publish or copy the return value. Neither
operation changes the saved jobs or errors, and both return to region zero. -/
private theorem Matched.pendingOnReturn (matched : Matched hidden a b)
    {reply : Res w Val} {t : State w} {A : HeapNode → Prop}
    (valid : ReturnsTo a.result reply) (returned : a.resume reply = .ok () t)
    (pending : CheckpointRoots A t) :
    reply.StateOutcome (CheckpointRoots A) ∧ t.region = 0 := by
  cases reply with
  | ok v s =>
    obtain ⟨action, _, ran⟩ := matched.returned (v := v) (s := s) valid
    rw [ran] at returned
    cases action <;> cases returned <;> exact ⟨⟨pending.queued, pending.errors⟩, rfl⟩
  | _ => cases returned

/-- One reached pair, one pre-call isolation check and the source queue
suffice. The target reply and the behavior of every target descendant
follow from the dispatch frames. -/
theorem Matched.observeQueued (matched : Matched hidden a b)
    (left : Reached p d a) (right : Reached q d b) (flag : Val)
    (state : b.atCall = a.atCall.assign hidden flag)
    {cells : List (Option Addr)}
    (isolated : CallIsolation.isolated a.atCall hidden cells a.callee [a.argument])
    (allocated : (a.atCall.cellAt a.result).isSome)
    {t : State w} (returned : a.resume a.production = .ok () t)
    (checked : CheckedQueue (n+15) hidden.region t) :
    ObservedWithJobs a hidden flag d p q (OutsideRow hidden.region)
      (CheckedQueue.Ready (n+15) hidden.region) := by
  obtain ⟨frame, graph⟩ := isolatedCallFrame isolated (Kind.dispatch .lexical n)
  have valid : ReturnsTo a.result a.production := ReturnsTo.of_preserves frame.preserves allocated
  obtain ⟨pending, root⟩ := matched.pendingOnReturn valid returned checked.roots
  have nz : hidden.region ≠ 0 := by
    simp only [CallIsolation.isolated, Bool.and_eq_true, bne_iff_ne] at isolated
    exact isolated.1.1.1.1
  refine matched.observeFromReply left right flag state frame valid (fun h => h.1 rfl)
    graph pending ?_ (fun _ _ => CheckedQueue.step nz flag)
  rw [returned]
  exact ⟨root ▸ Ne.symm nz, checked⟩

/-- Check the two reached states before the call. Only the source runs
past that boundary. Abrupt suffixes use the separate no-drain rule. -/
def checkQueued [DecidableEq w.σ] (left : Reached p d a) (right : Reached q d b)
    (hidden : Addr) (flag : Val) (roots : List (Option Addr)) :
    Except String (PLift (ObservedWithJobs a hidden flag d p q (OutsideRow hidden.region)
      (CheckedQueue.Ready (n+15) hidden.region))) := do
  let ⟨matched⟩ ← checkPair hidden a b
  let some ⟨state⟩ := StateMatch.state b.atCall (a.atCall.assign hidden flag)
    | throw "changed state outside the private assignment"
  if isolated : CallIsolation.isolated a.atCall hidden (some a.result :: roots) a.callee [a.argument] then
    if allocated : (a.atCall.cellAt a.result).isSome then
      match returned : a.resume a.production with
      | .ok () t =>
        let ⟨checked⟩ ← CheckedQueue.check (n+15) hidden.region (n+15) t
        return ⟨matched.observeQueued left right flag state isolated allocated returned checked⟩
      | _ => throw "suffix did not reach the checkpoint"
    else throw "missing result binding"
  else throw "call can reach the private region"

end EsmSplit.Approaches.Operations.MachinePrivate

end

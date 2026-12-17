module

public import Operations.MachinePrivate
public import EsmSplit.CoreJS.RegionFrame
public import EsmSplit.CoreJS.PrivateRoot
public import EsmSplit.CoreJS.CheckpointRoots
public import EsmSplit.CoreJS.Request.Frame
import EsmSplit.CoreJS.KeyLookup

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachinePrivate

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine MachineSites

variable {w : World} {n : Nat} {hidden result : Addr} {a b : Cut w n .lexical}

/-- Every public cell has the same complete binding. This also preserves
uninitialized cells, mutability, and every alias for the same address. -/
theorem publicCells {α : Type} (source : Res w α) (hidden : Addr) (flag : Val) :
    source.StateOutcome fun s => ∀ cell, cell ≠ hidden →
      (s.assign hidden flag).cellAt cell = s.cellAt cell := by
  cases source <;> first | trivial | exact fun cell h => State.cellAt_assign_other _ _ _ cell h

theorem Suffix.preserves {units : List LinkedUnit} {action : Action}
    (tail : Suffix hidden result units action) (s : State w) (v : Val) :
    (action.finish v s).StateOutcome fun t => t.cellAt hidden = s.cellAt hidden := by
  cases tail with
  | copy _ _ apart => exact State.cellAt_assign_other _ _ _ _ apart.symm
  | _ => rfl

/-- Recover the actual action once the returned value has been published. -/
theorem Matched.returned (matched : Matched hidden a b) {v : Val} {s : State w}
    (valid : ReturnsTo a.result (.ok v s)) :
    ∃ action, Suffix hidden a.result a.rest action ∧
      a.resume (.ok v s) = action.finish v (a.after v s) := by
  obtain ⟨action, tail, _⟩ := matched.rest
  obtain ⟨cell, bound⟩ := Option.isSome_iff_exists.mp (show (s.cellAt a.result).isSome = true from valid)
  refine ⟨action, tail, tail.run (s := a.after v s) (v := v) rfl (writable := cell.mutable) ?_ n⟩
  change (s.assign a.result v).cellAt a.result = _
  rw [State.cellAt_assign_self, bound]
  rfl

theorem Matched.preserves (matched : Matched hidden a b) {reply : Res w Val}
    (valid : ReturnsTo a.result reply)
    (kept : reply.StateOutcome fun s => s.cellAt hidden = a.atCall.cellAt hidden) :
    (a.resume reply).StateOutcome fun t => t.cellAt hidden = a.atCall.cellAt hidden := by
  cases reply with
  | ok v s =>
    obtain ⟨action, tail, ran⟩ := matched.returned (v := v) (s := s) valid
    have frame : (a.after v s).cellAt hidden = a.atCall.cellAt hidden :=
      (State.cellAt_assign_other s a.result v hidden matched.apart.symm).trans kept
    rw [ran, ← frame]
    exact tail.preserves _ _
  | _ => exact kept

/-- Publication and copying store only the safe return value. Neither
changes the FIFO or the callback errors. A throw keeps the reply's roots
even when no job will run. -/
theorem Matched.suffixFrame (matched : Matched hidden a b) {reply : Res w Val}
    {A : HeapNode → Prop} {cells : List (Option Addr)} (flag : Val)
    (valid : ReturnsTo a.result reply) (away : ¬ A (.cell hidden))
    (graph : reply.Accessible cells A (SafeVal A))
    (pending : reply.StateOutcome (CheckpointRoots A)) :
    (a.resume reply).StateOutcome fun t => VisibleFrame A t (t.assign hidden flag) := by
  cases reply with
  | ok v s =>
    obtain ⟨action, _, ran⟩ := matched.returned (v := v) (s := s) valid
    rw [ran]
    obtain ⟨safe, access⟩ := graph
    have after : Access cells A (a.after v s) := (access.assign a.result v safe).withRegion 0
    have saved : CheckpointRoots A s := pending
    have roots : CheckpointRoots A (a.after v s) := ⟨saved.queued, saved.errors⟩
    cases action with
    | done => exact roots.visible after away flag
    | copy dest =>
      have saved : CheckpointRoots A ((a.after v s).assign dest v) := ⟨roots.queued, roots.errors⟩
      exact saved.visible (after.assign dest v safe) away flag
    | raiseResult id | raiseNull id =>
      have saved : CheckpointRoots A { a.after v s with region := id+1 } := ⟨roots.queued, roots.errors⟩
      exact saved.visible (after.withRegion (id+1)) away flag
  | throw _ s =>
    exact CheckpointRoots.visible (s := s) pending graph.2 away flag
  | unknown _ s =>
    exact CheckpointRoots.visible (s := s) pending graph away flag
  | fuel | violated => trivial

private theorem checkpoint_preserves {P : State w → Prop} {r : Res w Unit}
    (empty : NoJobs r) (h : r.StateOutcome P) (n : Nat) :
    (checkpoint (n+1) r).StateOutcome P := by
  cases r with
  | ok v t =>
    have jobs : t.jobs.toList = [] := empty
    change (Machine.drainJobs (n+1) (n+1) t).StateOutcome P
    rw [drainJobs_of_empty (show t.jobs = #[] from Array.toList_inj.mp jobs)]
    unfold finishCheckpoint
    split <;> exact h
  | _ => exact h

variable {p q : Program} {d : Display}

/-- The complete program reply and the private and public binding observations. -/
def Observed (a : Cut w n .lexical) (hidden : Addr) (flag : Val) (d : Display) (p q : Program) : Prop :=
  let source := Machine.runProgram w d (n+15) p
  Machine.runProgram w d (n+15) q = replay hidden flag source ∧
  source.StateOutcome (fun s => s.cellAt hidden = a.atCall.cellAt hidden) ∧
  source.StateOutcome (fun s => ∀ cell, cell ≠ hidden →
    (s.assign hidden flag).cellAt cell = s.cellAt cell)

/-- The whole-program observation also retains the client's invariant
and the closed roots on every stateful exit. -/
def ObservedWithJobs (a : Cut w n .lexical) (hidden : Addr) (flag : Val) (d : Display)
    (p q : Program) (A : HeapNode → Prop) (P : State w → Prop) : Prop :=
  let source := Machine.runProgram w d (n+15) p
  Machine.runProgram w d (n+15) q = replay hidden flag source ∧
  source.StateOutcome (fun s => (P s ∧ VisibleFrame A s (s.assign hidden flag)) ∧
    s.cellAt hidden = a.atCall.cellAt hidden) ∧
  source.StateOutcome (fun s => ∀ cell, cell ≠ hidden →
    (s.assign hidden flag).cellAt cell = s.cellAt cell)

/-- In addition to private replay, retain the closed envelope of handed
objects, queued callbacks, capabilities, arguments and callback errors.
The client may restrict the step to reachable states with P. Every
dispatch must restore both properties, including on a stateful stop. -/
theorem Matched.observeWithJobs (matched : Matched hidden a b)
    (left : Reached p d a) (right : Reached q d b) (flag : Val)
    (equal : b.production = replay hidden flag a.production)
    (valid : ReturnsTo a.result a.production)
    (kept : a.production.StateOutcome fun s => s.cellAt hidden = a.atCall.cellAt hidden)
    {A : HeapNode → Prop} {P : State w → Prop}
    (ready : (a.resume a.production).StateOutcome fun s => P s ∧ VisibleFrame A s (s.assign hidden flag))
    (step : ∀ t, a.resume a.production = .ok () t →
      PrivateFrame.DrainStep (n+15) hidden flag (fun s => P s ∧ VisibleFrame A s (s.assign hidden flag))) :
    ObservedWithJobs a hidden flag d p q A P := by
  have before := matched.preserves valid kept
  obtain ⟨same, after⟩ := checkpoint_of_steps (r := a.resume a.production) step
    (by intro s ran; rw [ran] at ready; exact ready)
  refine ⟨?_, ?_, publicCells _ _ _⟩
  · rw [left.program, right.program, equal, matched.resume flag valid]
    exact same
  · rw [left.program]
    cases ran : a.resume a.production <;> rw [ran] at ready before
    case ok _ s =>
      have cell : s.cellAt hidden = a.atCall.cellAt hidden := before
      rw [← cell, ← ran]
      exact after s ran
    all_goals first | exact ⟨ready, before⟩ | trivial

/-- With an accessible call reply, only the saved jobs and errors need
a separate root check. The step law remains necessary for descendants. -/
theorem Matched.observeFromReply (matched : Matched hidden a b)
    (left : Reached p d a) (right : Reached q d b) (flag : Val)
    (state : b.atCall = a.atCall.assign hidden flag)
    (frame : FramesAt hidden.region (fun _ => False)
      (Machine.call (Kind.dispatch .lexical n) a.callee .undef [a.argument]) a.atCall)
    (valid : ReturnsTo a.result a.production)
    {A : HeapNode → Prop} {cells : List (Option Addr)} {P : State w → Prop}
    (away : ¬ A (.cell hidden))
    (graph : a.production.Accessible cells A (SafeVal A))
    (pending : a.production.StateOutcome (CheckpointRoots A))
    (ready : (a.resume a.production).StateOutcome P)
    (step : ∀ t, a.resume a.production = .ok () t →
      PrivateFrame.DrainStep (n+15) hidden flag (fun s => P s ∧ VisibleFrame A s (s.assign hidden flag))) :
    ObservedWithJobs a hidden flag d p q A P := by
  obtain ⟨equal, kept⟩ := matched.production flag state frame
  have visible := matched.suffixFrame flag valid away graph pending
  refine matched.observeWithJobs left right flag equal valid kept ?_ step
  cases ran : a.resume a.production <;> rw [ran] at ready visible <;>
    first | exact ⟨ready, visible⟩ | trivial

/-- One source ending determines all the public bindings at once.
Preserving the hidden binding on the source additionally needs the
corresponding property of the reply itself. -/
theorem Matched.observe (matched : Matched hidden a b)
    (left : Reached p d a) (right : Reached q d b) (flag : Val)
    (equal : b.production = replay hidden flag a.production)
    (valid : ReturnsTo a.result a.production)
    (empty : NoJobs (a.resume a.production))
    (kept : a.production.StateOutcome fun s => s.cellAt hidden = a.atCall.cellAt hidden) :
    Observed a hidden flag d p q := by
  refine ⟨matched.program left right flag equal valid empty, ?_, publicCells _ _ _⟩
  rw [left.program]
  exact checkpoint_preserves empty (matched.preserves valid kept) (n+14)

/-- The frame at the reached call supplies replay, private preservation and
destination liveness. Check allocation before invoking the callee. -/
theorem Matched.observeFramed (matched : Matched hidden a b)
    (left : Reached p d a) (right : Reached q d b) (flag : Val)
    (state : b.atCall = a.atCall.assign hidden flag)
    (frame : FramesAt hidden.region (fun _ => False)
      (Machine.call (Kind.dispatch .lexical n) a.callee .undef [a.argument]) a.atCall)
    (allocated : (a.atCall.cellAt a.result).isSome)
    (empty : NoJobs (a.resume a.production)) :
    Observed a hidden flag d p q := by
  obtain ⟨equal, kept⟩ := matched.production flag state frame
  exact matched.observe left right flag equal (ReturnsTo.of_preserves frame.preserves allocated) empty kept

/-- Observe the actual entry names on both layouts. Unique public names
allow aliases for a public cell but exclude ambiguous first matches. -/
theorem exported {pair : CheckedProbePair p q} (roots : PrivateRoot.Evidence pair hidden)
    (unique : (roots.bindings.map Prod.fst).Nodup) (flag : Val) (source : Res w Unit) :
    ∃ ys, exports w p = some roots.bindings ∧ exports w q = some ys ∧
      roots.bindings.Perm ys ∧ ∀ name,
        roots.bindings.lookup name = ys.lookup name ∧
        source.StateOutcome (fun s =>
          (ys.lookup name).bind (s.assign hidden flag).cellAt =
          (roots.bindings.lookup name).bind s.cellAt) := by
  obtain ⟨xs, ys, left, right, perm, cover⟩ := roots.coverage w
  have linked : exports w p = some roots.bindings := by
    unfold exports
    rw [link_from_probe pair.before]
    exact roots.resolved
  have eq := Option.some.inj (left.symm.trans linked)
  subst xs
  refine ⟨ys, linked, right, perm, fun name => ?_⟩
  have same := EntryExports.lookup_eq_of_perm perm unique name
  refine ⟨same, ?_⟩
  rw [← same]
  cases found : roots.bindings.lookup name with
  | none => cases source <;> first | trivial | rfl
  | some addr =>
    have stable := (cover name addr (Or.inl (lookup_mem found))).2.2
    cases source <;> first | exact stable _ _ | trivial

end EsmSplit.Approaches.Operations.MachinePrivate

end

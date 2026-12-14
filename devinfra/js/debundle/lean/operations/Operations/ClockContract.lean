module

public import Operations.MeasuredClock
public import Operations.SourceReplayWorld

@[expose] public section

namespace EsmSplit.Approaches.Operations.ClockContract

open CoreJS ModuleFiles

/-- External input, in call order. No monotonicity, spacing, or count
assumption about a different (e.g. instrumented) native execution. -/
def bits (t : MeasuredClock.Tape) : List UInt64 :=
  t.replay.now.toList.map fun n => (Float.ofNat n).toBits

/-- An independent check of the replies actually delivered by the VM world.
Store the observed IEEE bits, not a set of times or just the last cursor. -/
structure Ledger (rows : List UInt64) where
  seen : List UInt64
  remaining : List UInt64
  ordered : seen.reverse ++ remaining = rows

def Ledger.record {rows} (l : Ledger rows) (ms : Float) : Option (Ledger rows) :=
  match h : l.remaining with
  | [] => none
  | next :: rest =>
    if eq : ms.toBits = next then
      some ⟨ms.toBits :: l.seen, rest, by
        simpa [h, eq] using l.ordered⟩
    else none

theorem next_read {rows} {l r : Ledger rows} {ms : Float}
    (accepted : l.record ms = some r) :
    l.remaining = ms.toBits :: r.remaining ∧ r.seen = ms.toBits :: l.seen := by
  unfold Ledger.record at accepted
  split at accepted
  · contradiction
  · split at accepted
    · cases accepted
      simp_all
    · contradiction

def keep {α β γ : Type} (log : γ) (r : α × β) := (r.1, r.2, log)

def checkReply {rows} {α : Type} (l : Ledger rows) : Request × α → Request × α × Ledger rows
  | (.done (.prim (.num value)), next) =>
    match l.record value with
    | some log => (.done (.prim (.num value)), next, log)
    | none => (.unknown "unexpected Date.now reply", next, l)
  | (answer, next) => (answer, next, l)

/-- Keep every service and guard. Inspect only the existing no-argument,
non-constructing intrinsic protocol. Never turn exhaustion into a value. -/
def monitor (vm : World) (rows : List UInt64) : World :=
  { σ := vm.σ × Ledger rows
    init := (vm.init, ⟨[], rows, rfl⟩)
    step := fun f self args s => keep s.2 (vm.step f self args s.1)
    globalTypeof := fun n s => (vm.globalTypeof n s.1).map (keep s.2)
    hostRef := fun ref s => (vm.hostRef ref s.1).map (keep s.2)
    hostObject := vm.hostObject
    dataViewTag := fun n s => vm.dataViewTag n s.1
    errorInstance := fun n s => vm.errorInstance n s.1
    integerElement := fun b i s => vm.integerElement b i s.1
    hostSet := fun n k v s => (vm.hostSet n k v s.1).map (keep s.2)
    talk := fun msg s =>
      match msg with
      | .host IntrinsicName.dateNow _ [] false => checkReply s.2 (vm.talk msg s.1)
      | _ => keep s.2 (vm.talk msg s.1)
    sealed := vm.sealed
    absentRootKeys := vm.absentRootKeys
    hostTypeof := vm.hostTypeof
    hostInObject := vm.hostInObject
    hostIn := fun n k s => (vm.hostIn n k s.1).map (keep s.2)
    hostSetHandle := fun n k i f s => (vm.hostSetHandle n k i f s.1).map (keep s.2)
    hostGetValue := fun n k s => (vm.hostGetValue n k s.1).map (keep s.2)
    errorRealm := vm.errorRealm }

/-- A successful numeric reply moves exactly one row, at its actual bit
pattern, and preserves the underlying service's successor state. -/
theorem reply {vm : World} {rows : List UInt64} {s next : vm.σ}
    {l r : Ledger rows} {receiver : WVal} {ms : Float}
    (h : (monitor vm rows).talk (.host IntrinsicName.dateNow receiver [] false) (s, l) =
      (.done (.prim (.num ms)), next, r)) :
    vm.talk (.host IntrinsicName.dateNow receiver [] false) s = (.done (.prim (.num ms)), next) ∧
    l.remaining = ms.toBits :: r.remaining ∧ r.seen = ms.toBits :: l.seen := by
  change checkReply l (vm.talk (.host IntrinsicName.dateNow receiver [] false) s) = _ at h
  generalize vm.talk (.host IntrinsicName.dateNow receiver [] false) s = step at *
  unfold checkReply at h
  split at h
  · split at h
    · rename_i accepted
      cases h
      exact ⟨rfl, next_read accepted⟩
    · cases h
  · cases h
    rename_i impossible
    exact (impossible ms rfl).elim

abbrev world (ps : List HostPromise) (o : NodeObservations) (t : MeasuredClock.Tape) :=
  (HostPromise.premisesFor ps).specialize (monitor (MeasuredClock.base ps o t) (bits t))

variable {ps : List HostPromise} {o : NodeObservations} {t : MeasuredClock.Tape}

/-- A complete normal deployment needs both the independent ledger and
the original VM cursor. Neither fuel nor a model stop can supply a result. -/
def complete : Res (world ps o t) Unit → Bool
  | .ok () s =>
    s.world.state.2.remaining.isEmpty && s.world.state.1.2.nowConsumed == t.replay.now.size &&
      (t.replay.checkConsumed s.world.state.1.2).isOk
  | _ => false

theorem complete_exact {run : Res (world ps o t) Unit} (ok : complete run = true) :
    ∃ s, run = .ok () s ∧ s.world.state.2.seen.reverse = bits t ∧
      s.world.state.1.2.nowConsumed = t.replay.now.size ∧
      (t.replay.checkConsumed s.world.state.1.2).isOk = true := by
  cases run with
  | ok u s =>
    cases u
    simp only [complete, Bool.and_eq_true, List.isEmpty_iff, beq_iff_eq] at ok
    exact ⟨s, rfl, by simpa [ok.1.1] using s.world.state.2.ordered, ok.1.2, ok.2⟩
  | _ => simp [complete] at ok

variable {p : CallableReceiver.Plan} {tree : Readback}

/-- Conditional on this one supplied input, after physical decode and
installation. Neither an export nor a run in another VM supplies a premise
about hidden calls. In particular two equal stops do not suffice. -/
theorem physical (cert : SourceReplayWorld.Certified p tree)
    (ps : List HostPromise) (o : NodeObservations) (t : MeasuredClock.Tape) (fuel : Nat)
    (ok : complete (LiveClosureSource.run
      (RecursiveSource.call (W := world ps o t) (some cert.joined.view))
      p.final.startupDisplay fuel p.initial.installed) = true) :
    let start := LiveClosureSource.run
      (RecursiveSource.call (W := world ps o t) (some cert.joined.view))
      p.final.startupDisplay fuel
    ∃ s, start p.initial.installed = .ok () s ∧ start cert.candidate = .ok () s ∧
      s.world.state.2.seen.reverse = bits t ∧
      s.world.state.1.2.nowConsumed = t.replay.now.size ∧
      (t.replay.checkConsumed s.world.state.1.2).isOk = true := by
  obtain ⟨s, original, exactRows⟩ := complete_exact ok
  exact ⟨s, original, (cert.runs (world ps o t) fuel).symm.trans original, exactRows⟩

end EsmSplit.Approaches.Operations.ClockContract

end

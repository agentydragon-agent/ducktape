module

public import Operations.GraphTrace
public import Operations.MachineCheckpoint
public import Operations.OrderedExecution

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedMachine

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {w : World} {p q r : Program}

/-- Compare the whole checkpoint, including suspended frames and pending jobs.
An inert declaration can consume two ticks before the next statement runs. -/
def SameSchedule (p q : Program) : Prop :=
  ∀ w d (n : Nat), beforeJobs w d (n + 2) p = beforeJobs w d (n + 2) q

/-- Two layouts checked against the same installation need no small-bound
purity assumption on that installation to compare their checkpoints. -/
theorem SameSchedule.ofCommon (left : SameSchedule p q) (right : SameSchedule p r) :
    SameSchedule q r :=
  fun w d n => (left w d n).symm.trans (right w d n)

/-- Certify the linked schedules before specializing to a host world,
presentation or budget. The probe fixes both starts without replay. -/
theorem Evidence.schedule (ev : Evidence p q) (pair : CheckedProbePair p q) :
    SameSchedule p q := by
  intro w d n
  let l := pair.before.forWorld w d
  let r := pair.after.forWorld w d
  simp only [beforeJobs, M.bind_apply, l.equation, r.equation]
  exact ev.units l r (n + 2) (.inl (by omega))

/-- The ordered link already accounts for empty schedules at zero fuel.
Exactly the one-tick comparison remains for every-bound machine equality. -/
theorem SameSchedule.allOutcomes_iff (same : SameSchedule p q)
    (links : OrderedLinks p q) (worlds : World → Prop) :
    (∀ w, worlds w → ∀ d n, Machine.runProgram true w d n p = Machine.runProgram true w d n q) ↔
      ∀ w, worlds w → ∀ d, Machine.runProgram true w d 1 p = Machine.runProgram true w d 1 q := by
  constructor
  · exact fun h w hw d => h w hw d 1
  intro one w hw d fuel
  match fuel with
  | 0 =>
    apply MachineCheckpoint.transfer
    obtain ⟨pair, ready, _, empty, _, _⟩ := links
    have zero (us : List LinkedUnit) (s : State w) :
        Machine.runUnits true 0 us s = if us.isEmpty then .ok () s else .fuel := by
      cases us <;> rfl
    simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d,
      link_from_probe pair.after w d, zero, empty, ready]
  | 1 => exact one w hw d
  | n + 2 => exact MachineCheckpoint.transfer (same w d n)

/-- Only a normal source run in an admitted world supplies startup progress. -/
theorem SameSchedule.startup {ps w d n} (same : SameSchedule p q)
    (completed : StartupCompletes ps p d w (n + 2)) : MatchedStartup ps p q d :=
  completed.transfer (MachineCheckpoint.transfer (same w d n))

/-- The graph supplies both checked starts, order and the export permutation.
The extra executable check only inspects scopes and syntax. In particular
it never compares executions. Both machines use the final display. -/
theorem stagedEvidence {ps entry input} {state next : GraphState} {ops : List Operation}
    {existing : List String} {levels : Array (Option Level)} {refused : List LogRefusal}
    (initialized : GraphState.init ps entry input = .ok state)
    (runLog : applyKeepGoing (leveled (·.layout.strength) (·.apply · existing)) (state, #[]) ops =
      ((next, levels), refused))
    (inOrder : (next.layout.proof matches .ordered _) = true)
    {actual : Except String Program} (decoded : actual = .ok next.checked.program)
    (l : CheckedLink state.installed w next.startupDisplay)
    (r : CheckedLink next.layout.installed w next.startupDisplay)
    (ok : compatible (active l) (active r) = true) :
    reinstall actual next.templates = .ok next.layout.installed ∧
    l.ready = r.ready ∧ executableUnits l = executableUnits r ∧
    Evidence state.installed next.layout.installed ∧
    ∀ m ∈ state.before.modules, ∀ cells, EntryExports.resolve m.name l.linked = .ok cells →
      ∃ published, EntryExports.resolve m.name r.linked = .ok published ∧ cells.Perm published := by
  obtain ⟨installed, before, after, ready, units, exports⟩ :=
    GraphState.applyKeepGoing_checkedLayout initialized runLog inOrder w next.startupDisplay
  rw [unique before l, unique after r] at ready units exports
  exact ⟨by rw [decoded]; exact installed, ready, units,
    evidence (GraphState.applyKeepGoing_orderedLinks runLog inOrder) l r ok, exports⟩

/-- Specialize the certified layout to the caller's startup bound. -/
theorem staged {ps entry input} {state next : GraphState} {ops : List Operation}
    {existing : List String} {levels : Array (Option Level)} {refused : List LogRefusal}
    (initialized : GraphState.init ps entry input = .ok state)
    (runLog : applyKeepGoing (leveled (·.layout.strength) (·.apply · existing)) (state, #[]) ops =
      ((next, levels), refused))
    (inOrder : (next.layout.proof matches .ordered _) = true)
    {actual : Except String Program} (decoded : actual = .ok next.checked.program)
    (l : CheckedLink state.installed w next.startupDisplay)
    (r : CheckedLink next.layout.installed w next.startupDisplay)
    (ok : compatible (active l) (active r) = true) (n : Nat) :
    reinstall actual next.templates = .ok next.layout.installed ∧
    l.ready = r.ready ∧ executableUnits l = executableUnits r ∧
    Machine.runProgram true w next.startupDisplay (n+8) state.installed =
      Machine.runProgram true w next.startupDisplay (n+8) next.layout.installed ∧
    ∀ m ∈ state.before.modules, ∀ cells, EntryExports.resolve m.name l.linked = .ok cells →
      ∃ published, EntryExports.resolve m.name r.linked = .ok published ∧ cells.Perm published := by
  obtain ⟨installed, ready, units, ev, exports⟩ :=
    stagedEvidence initialized runLog inOrder decoded l r ok
  exact ⟨installed, ready, units, ev.run l r (n+8) (.inl (by omega)), exports⟩

/-- A normal machine result, a live read at the requested export and
settlement of the promise identified before draining. A stopped machine
has no observation, even if both sides stopped alike. -/
def observed (cells : EntryExports.Bindings) (live result promise : Addr)
    (value answer : Val) : Res w Unit → Bool
  | .ok () final =>
    cells.lookup "live" == some live && cells.lookup "result" == some result &&
    (final.cellAt live).bind Binding.value == some value &&
    (final.cellAt result).bind Binding.value == some (.obj promise) &&
    (final.objAt promise).bind Obj.promise == some (.fulfilled answer)
  | _ => false

private theorem read_at {s : State w} {a : Addr} {v : Val}
    (h : (s.cellAt a).bind Binding.value = some v) : readCell a s = .ok v s := by
  cases cell : s.cellAt a with
  | none => simp [cell] at h
  | some b =>
    obtain ⟨value, flag⟩ := b
    simp [cell] at h
    subst value
    simp only [readCell, M.bind_apply, getState, cell]
    rfl

theorem observed_success {cells : EntryExports.Bindings} {live result promise : Addr}
    {value answer : Val} {out : Res w Unit}
    (ok : observed cells live result promise value answer out = true) :
    cells.lookup "live" = some live ∧ cells.lookup "result" = some result ∧
    ∃ final, out = .ok () final ∧ readCell live final = .ok value final ∧
      readCell result final = .ok (.obj promise) final ∧
      (final.objAt promise).bind Obj.promise = some (.fulfilled answer) := by
  cases out with
  | ok unit final =>
    cases unit
    simp only [observed, Bool.and_eq_true, beq_iff_eq] at ok
    obtain ⟨⟨⟨⟨named, exported⟩, read⟩, identity⟩, settled⟩ := ok
    exact ⟨named, exported, final, rfl, read_at read, read_at identity, settled⟩
  | _ => simp [observed] at ok

end EsmSplit.Approaches.Operations.OrderedMachine

end

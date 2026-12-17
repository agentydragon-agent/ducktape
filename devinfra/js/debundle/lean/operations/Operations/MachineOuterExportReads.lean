module

public import Operations.MachineOuterPublication
public import Operations.TraceObservation

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineOuter

open CoreJS CoreJS.LinkedBehavior CoreJS.LinkedBehavior.JobObservation

variable {p q : Program} {w : World} {d : Display}

/-- Only outer calls use the supplied dispatcher. The production checkpoint
runs the ordinary machine jobs after a normal return and leaves a throw alone. -/
def runAt (l : CheckedLink p w d) (point : Checkpoint) (dispatch : Nat → Call w) (fuel : Nat) :
    Res w Unit :=
  let result := run dispatch fuel (unitsOf l.linked) l.ready
  match point with
  | .beforeDrain => result
  | .completed => MachineSites.checkpoint fuel result

theorem runAt_machine (l : CheckedLink p w d) (point : Checkpoint) (fuel : Nat) :
    runAt l point Machine.call fuel = checkpointRun point w d fuel p := by
  cases point <;> simp only [runAt, run_machine, checkpointRun, MachineCheckpoint.finish,
    beforeJobs, M.bind_apply, l.equation, MachineSites.checkpoint]

theorem Ready.runAt_eq (aligned : Ready p q) (l : CheckedLink p w d) (r : CheckedLink q w d)
    (point : Checkpoint) (dispatch : Nat → Call w) (fuel : Nat) :
    runAt l point dispatch fuel = runAt r point dispatch fuel := by
  simp only [runAt, aligned.runs l r dispatch fuel]

/-- The public name must resolve to the requested cell, even if another
cell holds the same value. Keep the startup exit separate from any failure
of the read itself, such as a binding left uninitialized by a throw. -/
def readExport (l : CheckedLink p w d) (point : Checkpoint) (dispatch : Nat → Call w) (fuel : Nat)
    (moduleName name : Name) (addr : Addr) : Option (Except Val Unit × Res w Val) :=
  match EntryExports.resolve moduleName l.linked with
  | .error _ => none
  | .ok cells =>
    if (name, addr) ∈ cells then
      match runAt l point dispatch fuel with
      | .ok () final => some (.ok (), readCell addr final)
      | .throw e final => some (.error e, readCell addr final)
      | _ => none
    else none

theorem readExport_iff (l : CheckedLink p w d) (point : Checkpoint) (dispatch : Nat → Call w)
    (fuel : Nat) (moduleName name : Name) (addr : Addr) (outcome : Except Val Unit) (reading : Res w Val) :
    readExport l point dispatch fuel moduleName name addr = some (outcome, reading) ↔
      ∃ cells, EntryExports.resolve moduleName l.linked = .ok cells ∧ (name, addr) ∈ cells ∧
        ∃ final, runAt l point dispatch fuel = (match outcome with
          | .ok () => .ok () final
          | .error e => .throw e final) ∧
          readCell addr final = reading := by
  cases found : EntryExports.resolve moduleName l.linked with
  | error => simp [readExport, found]
  | ok cells =>
    by_cases member : (name, addr) ∈ cells
    · cases outcome <;> cases ran : runAt l point dispatch fuel <;>
        simp [readExport, found, member, ran, and_assoc]
    · simp [readExport, found, member]

private theorem exportReads_of_runAt_eq {ps entry input} {state next : GraphState}
    {ops : List Operation} {existing : List String} {levels : Array (Option Level)} {refused : List LogRefusal}
    (initialized : GraphState.init ps entry input = .ok state)
    (log : applyKeepGoing (leveled (·.layout.strength) (·.apply · existing)) (state, #[]) ops =
      ((next, levels), refused))
    (ordered : (next.layout.proof matches .ordered _) = true)
    {m : CoreJS.Module} (original : m ∈ state.before.modules)
    {probe : CheckedLink state.installed World.probe []} {cells : EntryExports.Bindings}
    (resolved : EntryExports.resolve m.name probe.linked = .ok cells)
    (before : CheckedLink state.installed w d) (after : CheckedLink next.layout.installed w d)
    (point : Checkpoint) (dispatch : Nat → Call w) (fuel : Nat)
    (runs : runAt before point dispatch fuel = runAt after point dispatch fuel) (name : Name) (addr : Addr) :
    readExport before point dispatch fuel m.name name addr =
      readExport after point dispatch fuel m.name name addr := by
  obtain ⟨_, l, r, _, _, exports⟩ :=
    GraphState.applyKeepGoing_checkedLayout initialized log ordered w d
  rw [OrderedMachine.unique l before, OrderedMachine.unique r after] at exports
  have source : EntryExports.resolve m.name before.linked = .ok cells := by
    rw [OrderedMachine.unique before (probe.forWorld w d)]
    exact resolved
  obtain ⟨published, target, same⟩ := exports m original cells source
  simp only [readExport, source, target, same.mem_iff, runs]

/-- Only the retained log's final layout needs ordered evidence. A single
probe resolution suffices for every world, display, outer dispatch and
bound, on both sides of the job drain. No successful run is assumed. -/
theorem applyKeepGoing_exportReads {ps entry input} {state next : GraphState}
    {ops : List Operation} {existing : List String} {levels : Array (Option Level)} {refused : List LogRefusal}
    (initialized : GraphState.init ps entry input = .ok state)
    (log : applyKeepGoing (leveled (·.layout.strength) (·.apply · existing)) (state, #[]) ops =
      ((next, levels), refused))
    (ordered : (next.layout.proof matches .ordered _) = true)
    (aligned : Ready state.installed next.layout.installed)
    {m : CoreJS.Module} (original : m ∈ state.before.modules)
    {probe : CheckedLink state.installed World.probe []} {cells : EntryExports.Bindings}
    (resolved : EntryExports.resolve m.name probe.linked = .ok cells)
    (before : CheckedLink state.installed w d) (after : CheckedLink next.layout.installed w d)
    (point : Checkpoint) (dispatch : Nat → Call w) (fuel : Nat) (name : Name) (addr : Addr) :
    readExport before point dispatch fuel m.name name addr =
      readExport after point dispatch fuel m.name name addr := by
  exact exportReads_of_runAt_eq initialized log ordered original resolved before after point dispatch fuel
    (aligned.runAt_eq before after point dispatch fuel) name addr

open CoreJS.Machine in
/-- A normal module run cannot start at a statement-level Await. Such a
pause either stops while reading its operand or returns frames, not flow.
Whether the statement pauses on entry is independent of the world. -/
private theorem noInitialPause {w₀ : World} {env : Env} {stmt : Stmt} {s t : State w₀}
    {n : Nat} {flow : Flow} (ran : Machine.execStmt n env stmt s = .ok flow t) :
    Config.pause? (W := w) (.stmt env stmt, []) = none := by
  have original : Config.pause? (W := w₀) (.stmt env stmt, []) = none := by
    unfold Machine.execStmt at ran
    obtain ⟨r, _, done, finish⟩ := bind_ok ran
    cases n with
    | zero => cases done
    | succ n =>
      rw [Machine.run] at done
      cases pause : Config.pause? (W := w₀) (.stmt env stmt, []) with
      | none => rfl
      | some action =>
        obtain ⟨read, frames⟩ := action
        simp only [Config.stop?, Config.finished?, pause, map_eq_pure_bind] at done
        obtain ⟨_, _, _, paused⟩ := bind_ok done
        cases paused
        cases finish
  unfold Config.pause? at original ⊢
  split at original <;> first | contradiction | rfl

private def NoExit {α : Type} : Res w α → Prop
  | .ok .. | .throw .. => False
  | _ => True

open CoreJS.Machine in
/-- A guarded step can put a throw on the stack but needs another tick
to propagate it. No outer dispatch can yet have happened. -/
private theorem firstTick {env : Env} {stmt : Stmt} (s : State w)
    (noPause : Config.pause? (W := w) (.stmt env stmt, []) = none) :
    NoExit (Machine.execStmt 1 env stmt s) := by
  let c : Config := (.stmt env stmt, [])
  have first : Machine.run 1 c (W := w) =
      (step (hooks w 0) c >>= Machine.run 0) := by
    rw [Machine.run]
    simp only [c, Config.stop?, Config.finished?, noPause] <;> rfl
  change NoExit ((Machine.run 1 c >>= Ret.flow?) s)
  rw [first, M.bind_apply, M.bind_apply]
  cases h : step (hooks w 0) c s with
  | throw v t => exact absurd h (step_noThrow _ _ s v t)
  | _ => trivial

private theorem readExport_none_of_normal {w₀ : World} {d₀ : Display} {n : Nat} {final : State w₀}
    (normal : Machine.runProgram w₀ d₀ n p = .ok () final)
    (probe : CheckedLink p World.probe []) (nonempty : (unitsOf probe.linked).isEmpty = false)
    (point : Checkpoint) (dispatch : Nat → Call w) {fuel : Nat} (low : fuel < 2)
    (moduleName name : Name) (addr : Addr) :
    readExport (probe.forWorld w d) point dispatch fuel moduleName name addr = none := by
  have stopped : NoExit (run dispatch fuel (unitsOf probe.linked) (linkState w d probe.ready)) := by
    rw [run_small dispatch low]
    unfold Machine.runProgram at normal
    obtain ⟨_, _, linked, rest⟩ := bind_ok normal
    rw [link_from_probe probe w₀ d₀] at linked
    cases linked
    obtain ⟨_, _, units, _⟩ := bind_ok rest
    cases rows : unitsOf probe.linked with
    | nil => simp [rows] at nonempty
    | cons u us =>
      obtain ⟨id, stmt, env⟩ := u
      rw [rows, Machine.runUnits] at units
      obtain ⟨_, _, head, _⟩ := bind_ok units
      obtain ⟨_, ran, _⟩ := inRegion_ok_state head
      rcases (show fuel = 0 ∨ fuel = 1 by omega) with rfl | rfl
      · exact True.intro
      let s := {linkState w d probe.ready with region := id + 1}
      have stop := firstTick s (noInitialPause ran)
      rw [Machine.runUnits, M.bind_apply, inRegion_result]
      cases step : Machine.execStmt 1 env stmt s <;> rw [step] at stop <;>
        first | contradiction | exact True.intro
  have silent : NoExit (runAt (probe.forWorld w d) point dispatch fuel) := by
    change NoExit (run dispatch fuel (unitsOf (probe.forWorld w d).linked) (probe.forWorld w d).ready) at stopped
    unfold runAt
    cases point with
    | beforeDrain => exact stopped
    | completed =>
      cases done : run dispatch fuel (unitsOf (probe.forWorld w d).linked) (probe.forWorld w d).ready <;>
        rw [done] at stopped <;> first | contradiction | exact True.intro
  unfold readExport
  split
  · rfl
  split
  · cases done : runAt (probe.forWorld w d) point dispatch fuel <;>
      rw [done] at silent <;> first | contradiction | rfl
  · rfl

/-- Strict readback guarantees normal startup in some world. It rules
out a leading pause, so nonempty schedules expose no export at zero or
one tick, even when inert declarations change the first action. -/
theorem applyKeepGoing_exportReads_small {ps entry input} {state next : GraphState}
    {ops : List Operation} {existing : List String} {levels : Array (Option Level)} {refused : List LogRefusal}
    (initialized : GraphState.init ps entry input = .ok state)
    (log : applyKeepGoing (leveled (·.layout.strength) (·.apply · existing)) (state, #[]) ops =
      ((next, levels), refused))
    (ordered : (next.layout.proof matches .ordered _) = true)
    {actual : Except String Program} (readback : next.Readback false actual)
    {m : CoreJS.Module} (original : m ∈ state.before.modules)
    {probe : CheckedLink state.installed World.probe []} {cells : EntryExports.Bindings}
    (resolved : EntryExports.resolve m.name probe.linked = .ok cells)
    (before : CheckedLink state.installed w d) (after : CheckedLink next.layout.installed w d)
    (point : Checkpoint) (dispatch : Nat → Call w) {fuel : Nat} (low : fuel < 2) (name : Name) (addr : Addr) :
    readExport before point dispatch fuel m.name name addr =
      readExport after point dispatch fuel m.name name addr := by
  have links := GraphState.applyKeepGoing_orderedLinks log ordered
  obtain ⟨pair, _, _, empty, _, _⟩ := links
  cases left : (unitsOf pair.before.linked).isEmpty with
  | true =>
    have right := empty.symm.trans left
    have aligned := ready (GraphState.applyKeepGoing_orderedLinks log ordered) pair
      (by simp [OrderedMachine.active, OrderedMachine.activeRows, List.isEmpty_iff.mp left, List.isEmpty_iff.mp right, compatible])
      (by simp [OrderedMachine.sameStart, List.isEmpty_iff.mp left, List.isEmpty_iff.mp right, OrderedMachine.pureStart])
    exact applyKeepGoing_exportReads initialized log ordered aligned original resolved
      before after point dispatch fuel name addr
  | false =>
    obtain ⟨_, _, started⟩ := readback.startup rfl _ readback.installed
    obtain ⟨_, source, target⟩ := started.normal
    rw [GraphState.applyKeepGoing_baseline log] at source
    rw [OrderedMachine.unique before (pair.before.forWorld w d),
        OrderedMachine.unique after (pair.after.forWorld w d),
        readExport_none_of_normal source pair.before left point dispatch low,
        readExport_none_of_normal target pair.after (empty.symm.trans left) point dispatch low]

/-- A strict batch publishes all original export observations below two
ticks. Above that cutoff only the active scopes need checking; the first
raw action need not match. The original bound is used on both sides. -/
def BatchReads (state next : GraphState) : Prop :=
  ∀ m ∈ state.before.modules, ∀ (probe : CheckedLink state.installed World.probe []) cells,
    EntryExports.resolve m.name probe.linked = .ok cells →
    ∀ (world : World) (display : Display) (before : CheckedLink state.installed world display)
      (after : CheckedLink next.layout.installed world display) (point : Checkpoint)
      (dispatch : Nat → Call world) (fuel : Nat) (name : Name) (addr : Addr),
      (2 ≤ fuel → compatible (OrderedMachine.active before) (OrderedMachine.active after) = true) →
      readExport before point dispatch fuel m.name name addr =
        readExport after point dispatch fuel m.name name addr

theorem applyKeepGoing_batchReads {ps entry input} {state next : GraphState}
    {ops : List Operation} {existing : List String} {levels : Array (Option Level)} {refused : List LogRefusal}
    (initialized : GraphState.init ps entry input = .ok state)
    (log : applyKeepGoing (leveled (·.layout.strength) (·.apply · existing)) (state, #[]) ops =
      ((next, levels), refused))
    (ordered : (next.layout.proof matches .ordered _) = true)
    {actual : Except String Program} (readback : next.Readback false actual) :
    BatchReads state next := by
  intro m original probe cells resolved world display before after point dispatch fuel name addr scopes
  by_cases low : fuel < 2
  · exact applyKeepGoing_exportReads_small initialized log ordered readback original resolved
      before after point dispatch low name addr
  refine exportReads_of_runAt_eq initialized log ordered original resolved before after point dispatch fuel ?_ name addr
  have same := ordered_full dispatch (GraphState.applyKeepGoing_orderedLinks log ordered)
    before after (scopes (by omega)) fuel (by omega)
  simp only [runAt, same]

end EsmSplit.Approaches.Operations.MachineOuter

end

module

public import Operations.GraphTrace
public import Operations.RegistrationFrame
public import Operations.StartupTransfer
public import Operations.MachineCheckpoint

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

/-- A registration reply can end startup abruptly. Keep the state at the
reply in either case; a model stop cannot witness a write. -/
def EvaluatorRegistrationWrite {w : World} (program : Program) (display : Display) (fuel : Nat)
    (owner name : String) (cell : Addr) (value : Val) (outcome : Except Val Unit)
    (final : State w) : Prop :=
  (∃ link : CheckedLink program World.probe [], ∃ bindings,
    EntryExports.resolve owner link.linked = .ok bindings ∧ (name, cell) ∈ bindings) ∧
  runProgram w display fuel program = (match outcome with
    | .ok () => .ok () final
    | .error err => .throw err final) ∧
  final.cellAt cell = some ⟨some value, true⟩

/-- A registration write observed on the suspending machine, including its
normal FIFO drain. A model stop cannot witness a write. -/
def RegistrationWrite {w : World} (program : Program) (display : Display) (fuel : Nat)
    (owner name : String) (cell : Addr) (value : Val) (outcome : Except Val Unit)
    (final : State w) : Prop :=
  (∃ link : CheckedLink program World.probe [], ∃ bindings,
    EntryExports.resolve owner link.linked = .ok bindings ∧ (name, cell) ∈ bindings) ∧
  Machine.runProgram true w display fuel program = (match outcome with
    | .ok () => .ok () final
    | .error err => .throw err final) ∧
  final.cellAt cell = some ⟨some value, true⟩

/-- Read an entry binding after any number of private initializer moves.
The same name still denotes the same mutable cell, including on a throw.
The target state is a result of the proof, not a required common input. -/
theorem RegistrationFrame.Transfer.entryWrite {p q : Program} (moves : RegistrationFrame.Transfer p q)
    (after : CheckedLink q World.probe []) {w : World} {display n name cell value outcome} {s : State w}
    (source : EvaluatorRegistrationWrite p display (n+2) p.entry name cell value outcome s) :
    ∃ t : State w, EvaluatorRegistrationWrite q display (n+2) q.entry name cell value outcome t ∧
      s.heap = t.heap ∧ s.world = t.world ∧ s.out = t.out := by
  obtain ⟨⟨before, rows, resolved, found⟩, run, read⟩ := source
  obtain ⟨xs, ys, left, right, perm, runs⟩ := moves w
  unfold exports at left right
  rw [(before.forWorld w []).equation] at left
  rw [(after.forWorld w []).equation] at right
  change (EntryExports.resolve p.entry before.linked).toOption = some xs at left
  change (EntryExports.resolve q.entry after.linked).toOption = some ys at right
  rw [resolved] at left
  cases Option.some.inj left
  have target : EntryExports.resolve q.entry after.linked = .ok ys := by
    cases h : EntryExports.resolve q.entry after.linked <;> rw [h] at right
    · cases right
    · exact congrArg Except.ok (Option.some.inj right)
  have rel := (runs display n).1
  rw [run] at rel
  have published := perm.mem_iff.mp found
  cases outcome with
  | ok u =>
    cases u
    exact ⟨s, ⟨⟨after, ys, target, published⟩, (rel.normal s).mp rfl, read⟩, rfl, rfl, rfl⟩
  | error err =>
    obtain ⟨t, thrown, agree, rest⟩ := rel.thrown
    exact ⟨t, ⟨⟨after, ys, target, published⟩, thrown,
      (agree cell ⟨name, found⟩).symm.trans read⟩, rest⟩

/-- Transfer a public write through the reinstalled files from the actual
pre-drain checkpoint. Equality there also transfers the exact FIFO drain and
the state observed after a normal completion or throw. -/
theorem GraphState.CertifiedOutput.registrationWrite {state : GraphState}
    {actual : Except String Program} {candidate : Program} (checked : state.CertifiedOutput actual candidate)
    (after : CheckedLink candidate World.probe [])
    {original : CoreJS.Module} (member : original ∈ state.before.modules)
    {w : World} {display fuel name cell value outcome} {final : State w}
    (checkpoint : beforeJobs w display fuel state.installed =
      beforeJobs w display fuel state.layout.installed)
    (source : RegistrationWrite state.installed display fuel original.name name cell value outcome final) :
    RegistrationWrite candidate display fuel original.name name cell value outcome final := by
  have same := checked.target
  subst candidate
  obtain ⟨⟨before, cells, resolved, found⟩, run, read⟩ := source
  obtain ⟨published, target, perm⟩ :=
    state.layout.publicExports before after original member cells resolved
  exact ⟨⟨after, published, target, perm.mem_iff.mp found⟩,
    (MachineCheckpoint.transfer checkpoint).symm.trans run, read⟩

end EsmSplit.Approaches.Operations

end

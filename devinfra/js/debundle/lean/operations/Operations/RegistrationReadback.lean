module

public import Operations.GraphTrace
public import Operations.StartupTransfer
public import Operations.MachineCheckpoint

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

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

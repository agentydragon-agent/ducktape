module

public import Operations.DeploymentStartup
public import Operations.Graph
public import Operations.MachineCheckpoint
public import Operations.OrderedExecution
public import EsmSplit.CoreJS.EntryExports

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

/-- One ending supplies all public reads, the output log and the host state
(including handed-out object identities). A model stop supplies no ending. -/
@[expose] def PublicEnding {w : World} (program : Program) (names : EntryExports.Bindings)
    (display : Display) (error : Option Val)
    (output : Array String) (host : Host w) (reads : Addr → Res w Val) : Prop :=
  ∃ final, Machine.Suspending.Ends w display program (MachineCheckpoint.ending error final final) ∧
    final.out = output ∧ final.world = host ∧ ∀ binding ∈ names, readCell binding.2 final = reads binding.2

/-- Use the staged decode evidence required by the deployment report. For
every resolved original namespace, the installed output admits exactly the
same joint observations after a return or throw in any world and display.
A normal run includes the job drain. This does not prove progress. -/
theorem GraphState.orderedPublication {state : GraphState} {deployment startup actual}
    (accepted : state.checkDeploymentStartup deployment = .ok startup)
    (published : startup.Verified actual)
    (pair : CheckedProbePair state.installed state.layout.installed)
    (evidence : OrderedMachine.Evidence state.installed state.layout.installed) :
    (state.checked.parts.filterMap fun part => if part.standIn then some part.original else none) = [] ∧
    reinstall actual state.templates = .ok state.layout.installed ∧
    ∀ {w : World} {display : Display} (before : CheckedLink state.installed w display)
      (m : CoreJS.Module), m ∈ state.before.modules →
      ∀ names, EntryExports.resolve m.name before.linked = .ok names →
        ∃ after : CheckedLink state.layout.installed w display, ∃ exported,
          EntryExports.resolve m.name after.linked = .ok exported ∧ names.Perm exported ∧
          ∀ error output (host : Host w) reads,
            PublicEnding state.installed names display error output host reads ↔
              PublicEnding state.layout.installed exported display error output host reads := by
  obtain ⟨full, same⟩ := checkDeploymentStartup_fullLayout accepted
  refine ⟨full, published.1.trans (congrArg Except.ok same), ?_⟩
  intro w display before m original names resolved
  let after := pair.after.forWorld w display
  obtain ⟨exported, found, perm⟩ := state.preservesPublicExports before after m original names resolved
  refine ⟨after, exported, found, perm, ?_⟩
  intro error output host reads
  simp only [PublicEnding, evidence.ends pair w display, perm.mem_iff]

end EsmSplit.Approaches.Operations

end

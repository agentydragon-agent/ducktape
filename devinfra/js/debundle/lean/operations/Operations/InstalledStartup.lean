module

public import Operations.FixedLayoutContract

public section
namespace EsmSplit.Approaches.Operations.InstalledStartup

open CoreJS CoreJS.LinkedBehavior ModuleFiles

/-- Execution evidence on the program reinstalled from this readback. Both
checkpoints use the staged display. The caller establishes placement and
identifies this program with the selected attempt separately. -/
structure Receipt (ps : List HostPromise) (input : GraphInput) (source view : GraphState)
    (tree : Readback) (w : World) (k : Nat) where
  program : Program
  installed : reinstall (GraphRealization.decode input view tree) view.templates = .ok program
  baseline : MachineStartup.Evidence ps source.installed w view.startupDisplay k
  outcomes : Strength.Holds .allOutcomes (HostPromise.Worlds ps) source.installed program
  checkpoint : beforeJobs w view.startupDisplay k program = .ok () baseline.evaluated
  normal : Machine.runProgram w view.startupDisplay k program = .ok () baseline.final

/-- Replay the decoder and templates on the callback's tree. The verifier is
given only the freshly checked links; it cannot supply a different candidate. -/
def check {ps : List HostPromise} (input : GraphInput) (source view : GraphState)
    (tree : Readback) {w : World} {k : Nat}
    (src : MachineStartup.Evidence ps source.installed w view.startupDisplay k)
    (verify : ∀ {q : Program}, CheckedProbePair source.installed q →
      Except String (Σ' _ : FixedLayout.Exact ps source.installed q,
        beforeJobs w view.startupDisplay k source.installed = beforeJobs w view.startupDisplay k q)) :
    Except String (Receipt ps input source view tree w k) := do
  match installed : reinstall (GraphRealization.decode input view tree) view.templates with
  | .error why => throw why
  | .ok q =>
    let links ← checkProbePair source.installed q
    let ⟨exactLayout, same⟩ ← verify links
    have normal := (exactLayout.startup src same).choose_spec.2.2
    return ⟨q, installed, src, exactLayout.allOutcomes, same.symm.trans src.beforeJobs_eq, normal⟩

end EsmSplit.Approaches.Operations.InstalledStartup
end

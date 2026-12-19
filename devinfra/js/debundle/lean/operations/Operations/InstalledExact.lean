module

public import Operations.CommonValidator
public import Operations.GraphTrace

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

/-- Semantic evidence for a particular installed baseline and candidate.
The original modules are the public interface of the uninstalled graph.
This record has no selection, placement, or emission history. -/
structure InstalledExact (ps : List HostPromise) (originals : List CoreJS.Module) (p q : Program) : Prop where
  evaluator : Strength.Holds .allOutcomes (HostPromise.Worlds ps) p q
  machine : MachineFamily.CheckedFor (HostPromise.Worlds ps) p q
  publicExports : PreservesPublicExports originals p q

namespace InstalledExact

variable {ps : List HostPromise} {originals : List CoreJS.Module} {p q : Program}

/-- The exact layout already supplies entry export identity. All-original-module
export preservation is a separate gate, even for a checker valid in every world. -/
theorem ofResult (r : CommonValidator.Result p q) (publicNames : PreservesPublicExports originals p q) :
    InstalledExact ps originals p q :=
  ⟨(r.exactLayout ps).allOutcomes, ⟨(r.exactLayout ps).exports, fun w _ => r.checkpoint w⟩, publicNames⟩

/-- The existing graph startup receipt needs a completed source at the same
display and fuel; machine equality alone also allows matching throws or fuel. -/
theorem startup (c : InstalledExact ps originals p q) {w d n} (source : StartupCompletes ps p d w n) :
    StartupAt ps p q d w n :=
  source.transfer (c.machine.before w source.1 d n)

/-- Readback consumes an independently established graph and decode. Neither
the prior graph nor a prepared batch can stand in for the resulting layout. -/
theorem readback {s : GraphState} {actual : Except String Program}
    (c : InstalledExact s.promises s.before.modules s.installed s.layout.installed)
    (decoded : actual = .ok s.checked.program)
    (installed : reinstall actual s.templates = .ok s.layout.installed)
    {w n} (source : StartupCompletes s.promises s.installed s.startupDisplay w n) :
    s.Readback false actual :=
  s.readback decoded installed (fun _ => ⟨w, n, c.startup source⟩)

end InstalledExact
end EsmSplit.Approaches.Operations
end

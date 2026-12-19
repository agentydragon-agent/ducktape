module

public import Operations.CommonNext
public import Operations.GraphRealization
import all Operations.Graph

namespace EsmSplit.Approaches.Operations.StepReadback

open CoreJS CoreJS.LinkedBehavior ModuleFiles

/-- The physical receipt depends on the actual graph step, not on which policy
produced its exact certificate. -/
public structure Staged {s moves parts q} (step : CommonNext.Step s moves parts q) (input : GraphInput)
    (tree : Readback) (w : World) (fuel : Nat) : Prop where
  files : step.next.CertifiedOutput (GraphRealization.decode input step.next tree) q
  placement : PlacementIntent.Verified s.before s.widths (s.layout.moves ++ moves)
    (GraphRealization.decode input step.next tree)
  publicExports : PreservesPublicExports s.before.modules s.installed q
  evaluator : runProgram w step.next.startupDisplay fuel s.installed = runProgram w step.next.startupDisplay fuel q
  machine : StartupAt step.next.promises s.installed q step.next.startupDisplay w fuel

public theorem filesOfChecked {s : GraphState} {existing moves rows order flag} {a : MotionAttempt s}
    (step : CommonNext.Step s moves a.parts a.candidate)
    (seen : s.observeBeforeMotion existing moves rows order flag = .ok a)
    {input initial tree} (physical : GraphRealization.Checked input initial step.next tree) :
    reinstall (GraphRealization.decode input step.next tree) step.next.templates = .ok a.candidate ∧
    PlacementIntent.Verified s.before s.widths (s.layout.moves ++ moves)
      (GraphRealization.decode input step.next tree) := by
  have prepared := (s.observeBeforeMotion_placement seen).2
  have raw := (s.observeBeforeMotion_parts seen).1
  have entry : step.next.entry = a.program.entry :=
    step.placed.entry.trans (congrArg Program.entry step.original |>.trans prepared.entry.symm)
  have program : step.next.checked.program = a.program := by
    rw [raw] at entry ⊢
    simp only [GraphState.checked, GraphState.together, step.settled, entry]
  have installed : reinstall (GraphRealization.decode input step.next tree) step.next.templates = .ok a.candidate := by
    rw [physical.decoded]
    exact step.installed
  exact ⟨installed, prepared.readback (physical.decoded.trans (congrArg Except.ok program))⟩

public theorem ofChecked {s : GraphState} {existing moves rows order flag} {a : MotionAttempt s}
    (step : CommonNext.Step s moves a.parts a.candidate)
    (seen : s.observeBeforeMotion existing moves rows order flag = .ok a)
    (certificate : InstalledExact step.next.promises s.before.modules s.installed a.candidate)
    {input initial tree w fuel} (physical : GraphRealization.Checked input initial step.next tree)
    (source : StartupCompletes step.next.promises s.installed step.next.startupDisplay w fuel) :
    Staged step input tree w fuel := by
  obtain ⟨installed, placement⟩ := filesOfChecked step seen physical
  have startup := certificate.startup source
  refine ⟨⟨?_, installed⟩, placement,
    certificate.publicExports, certificate.evaluator w source.1 _ _, startup⟩
  apply step.next.readback physical.decoded (installed.trans (congrArg Except.ok step.target.symm))
  intro _
  rw [step.target, step.baseline]
  exact ⟨w, fuel, startup⟩

end EsmSplit.Approaches.Operations.StepReadback

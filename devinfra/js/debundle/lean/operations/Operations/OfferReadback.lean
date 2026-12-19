module

public import Operations.OfferGraph
public import Operations.GraphRealization
import all Operations.Graph

namespace EsmSplit.Approaches.Operations.OfferReadback

open CoreJS CoreJS.LinkedBehavior ModuleFiles BatchSelection

/-- A strict file receipt for one installed offer. The decoder uses the actual
next graph. Ownership uses the original widths and all requests, including
those before this batch. Both semantics refer to the reinstalled winner. -/
public structure Staged {s b} (i : OfferGraph.Installed s b) (input : GraphInput)
    (tree : Readback) (w : World) (fuel : Nat) : Prop where
  files : i.step.next.CertifiedOutput (GraphRealization.decode input i.step.next tree) i.winner.a.candidate
  placement : PlacementIntent.Verified s.before s.widths (s.layout.moves ++ b.moves)
    (GraphRealization.decode input i.step.next tree)
  publicExports : PreservesPublicExports s.before.modules s.installed i.winner.a.candidate
  evaluator : runProgram w i.step.next.startupDisplay fuel s.installed =
    runProgram w i.step.next.startupDisplay fuel i.winner.a.candidate
  machine : StartupAt i.step.next.promises s.installed i.winner.a.candidate i.step.next.startupDisplay w fuel

/-- Transport the scan and source startup at their original indices. No
selection, motion check or installation comparison is needed in this proof. -/
public theorem ofChecked {s b input initial tree w fuel} (i : OfferGraph.Installed s b)
    (physical : GraphRealization.Checked input initial i.step.next tree)
    (source : StartupCompletes i.step.next.promises s.installed i.step.next.startupDisplay w fuel) :
    Staged i input tree w fuel := by
  have prepared := (s.observeBeforeMotion_placement i.winner.seen).2
  have raw := (s.observeBeforeMotion_parts i.winner.seen).1
  have entry : i.step.next.entry = i.winner.a.program.entry := by
    exact i.step.placed.entry.trans (congrArg Program.entry i.step.original |>.trans prepared.entry.symm)
  have program : i.step.next.checked.program = i.winner.a.program := by
    rw [raw] at entry ⊢
    simp only [GraphState.checked, GraphState.together, i.step.settled, entry]
  have installed : reinstall (GraphRealization.decode input i.step.next tree) i.step.next.templates =
      .ok i.winner.a.candidate := by
    rw [physical.decoded]
    exact i.step.installed
  let exactProof : InstalledExact i.step.next.promises s.before.modules s.installed i.winner.a.candidate :=
    InstalledExact.ofResult i.winner.cert.motion i.winner.cert.publicExports
  have startup := exactProof.startup source
  refine ⟨⟨?_, installed⟩, prepared.readback (physical.decoded.trans (congrArg Except.ok program)),
    exactProof.publicExports, exactProof.evaluator w source.1 _ _, startup⟩
  apply i.step.next.readback physical.decoded (installed.trans (congrArg Except.ok i.step.target.symm))
  intro _
  rw [i.step.baseline, i.step.target]
  exact ⟨w, fuel, startup⟩

end EsmSplit.Approaches.Operations.OfferReadback

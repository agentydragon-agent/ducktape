module

public import Operations.PromisedOfferTree
public import Operations.CommonNext

namespace EsmSplit.Approaches.Operations.PromisedGraph

open CoreJS CoreJS.LinkedBehavior BatchSelection OfferTree

/-- Graph worlds satisfy the effective assumptions of the actual winning pair. -/
public theorem exactFor (w : PromisedWinner s b) :
    InstalledExact s.promises s.before.modules s.installed w.a.candidate := by
  let eff := InstalledExact.ofResultFor w.cert.motion w.cert.publicExports
  let admit := (effectiveFor s.promises w.a.pair).2
  exact ⟨Strength.Holds.mono eff.evaluator admit,
    ⟨eff.machine.sameExports, fun world hw => eff.machine.before world (admit world hw)⟩, eff.publicExports⟩

/-- Store the indexed row and machine proofs. The compatibility plan records
no supplied script; startup consumes the conditional proof directly. -/
@[expose] public def install (w : PromisedWinner s b) : CommonNext.Step s b.moves w.a.parts w.a.candidate :=
  let pair := w.a.pair
  let ready := w.handoff.1
  let rows := LinkedRows.ofLinks pair.before pair.after
  let admit := (effectiveFor s.promises pair).2
  let cert : rows.Certificate s.promises .allOutcomes := by
    refine ⟨ready, promises s w.a, admit, .exactRuns ?_⟩
    intro world hw d n
    rw [← rows.left_eq, ← rows.right_eq]
    have runs := w.cert.motion.exactLayout.rows world hw d n (pair.before.forWorld world d) (pair.after.forWorld world d)
    change runUnits n (unitsOf pair.before.linked) (linkState world d pair.before.ready) =
      runUnits n (unitsOf pair.after.linked) (linkState world d pair.after.ready) at runs
    rwa [← ready] at runs
  let work := MachineFamily.prepare pair (OrderedMachine.scheduleRows pair) (some ⟨ready⟩)
  let proof : MoveProof s.promises s.installed w.a.candidate :=
    .behavioral .allOutcomes (.linked cert) (.conditional (exactFor w).machine work (.supplied none))
  let raw := (s.observeBeforeMotion_parts w.seen).1
  let place := s.observeBeforeMotion_placement w.seen
  CommonNext.fromProof s b.moves w.a.parts pair proof rfl w.cert.publicExports
    (by rw [← raw]; exact place.1) (by rw [← raw]; exact place.2)

public theorem profile (w : PromisedWinner s b) : (install w).next.promises = s.promises := by
  rfl

end EsmSplit.Approaches.Operations.PromisedGraph

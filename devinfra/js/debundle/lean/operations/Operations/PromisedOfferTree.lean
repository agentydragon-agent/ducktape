module

public import Operations.OfferTree
public import Operations.CommonEntry

@[expose] public section
namespace EsmSplit.Approaches.Operations.BatchSelection.OfferTree

open CoreJS CoreJS.LinkedBehavior

abbrev promises (s : GraphState) (a : MotionAttempt s) := (effectiveFor s.promises a.pair).1

/-- The only assumptions of the movement certificate are the ones computed
from this attempt's pair. The stored equality identifies the chooser itself. -/
structure Promised (s : GraphState) (a : MotionAttempt s) where
  motion : CommonValidator.ResultFor (promises s a) s.installed a.candidate
  checked : CommonValidator.checkFor (promises s a) a.pair = .ok motion
  entry : SameExports s.installed a.candidate
  publicExports : PreservesPublicExports s.before.modules s.installed a.candidate

def promised (s : GraphState) : Policy s where
  Cert := Promised s
  check a := do
    match hit : CommonValidator.checkFor (promises s a) a.pair with
    | .error why => throw (Refusal.ofReason why)
    | .ok motion =>
      let ⟨entry, publicNames⟩ := (← a.checkExports.get).down
      return ⟨motion, hit, entry, publicNames⟩
  sound a c _ := ⟨Strength.Holds.mono c.motion.exactLayout.allOutcomes
    (effectiveFor s.promises a.pair).2, c.entry, c.publicExports⟩

abbrev PromisedWinner (s : GraphState) (b : Batch) := AcceptedBy s b (promised s)

/-- No additional checks at handoff: the selected attempt owns both the
ready-state proof and the admitted-world checkpoint at every display/fuel. -/
theorem PromisedWinner.handoff (w : PromisedWinner s b) :
    w.a.pair.before.ready = w.a.pair.after.ready ∧
    (∀ world, HostPromise.Worlds s.promises world → ∀ display n,
      beforeJobs world display n s.installed = beforeJobs world display n w.a.candidate) ∧
    s.FromBatchPlan b.existing b.moves b.rows b.order w.flag w.a.parts ∧
    SameExports s.installed w.a.candidate ∧
    PreservesPublicExports s.before.modules s.installed w.a.candidate :=
  ⟨CommonValidator.readyOfCheckFor w.cert.checked,
   fun world hw => w.cert.motion.checkpoint world ((effectiveFor s.promises w.a.pair).2 world hw),
   (GraphState.observeBeforeMotion_parts w.seen).2, w.cert.entry, w.cert.publicExports⟩

end EsmSplit.Approaches.Operations.BatchSelection.OfferTree
end

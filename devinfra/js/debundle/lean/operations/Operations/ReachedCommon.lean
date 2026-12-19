module

public import Operations.ReachedBatch
public import Operations.CommonEntry

public section

namespace EsmSplit.Approaches.Operations.BatchSelection.Reached

open CoreJS CoreJS.LinkedBehavior

/-- A schedule certificate alone does not settle the public interface. -/
structure Certified (s : GraphState) (q : Program) where
  motion : CommonValidator.Result s.installed q
  entry : SameExports s.installed q
  publicExports : PreservesPublicExports s.before.modules s.installed q

def certify (s : GraphState) {q} (pair : CheckedProbePair s.installed q) (exports : ExportGate s q) :
    Except Refusal (Certified s q) := do
  let motion ← (CommonValidator.check pair).mapError Refusal.ofReason
  let ⟨entry, others⟩ := (← exports.get).down
  return ⟨motion, entry, others⟩

abbrev Alternative := Except Refusal (Bool × Strength)

/-- An alternative receipt labels only a pair actually offered by the original selector. -/
def commonVisit (s : GraphState) : Visit s Alternative := fun flag _ pair exports =>
  (certify s pair exports).map fun cert =>
    have _all := (cert.motion.exactLayout s.promises).allOutcomes
    have _checkpoint := cert.motion.checkpoint
    (flag, .allOutcomes)

private def offered : Check Alternative → Alternative
  | .beforeLink e => .error e
  | .linked _ note _ _ => note

/-- Run the existing preference rule on observed alternative verdicts.
A full original bypassed retry planning; when the alternative needs that
retry there is no evidence from which to select or even infer an offer. -/
def commonDecision : Trace Alternative → Option Alternative
  | .prepareFailed e | .plainPlanFailed e => some (.error e)
  | .checked plain retry => Id.run do
    let first := offered plain
    let kept := match retry with
      | .checked a => some (offered a)
      | .planFailed e => some (.error e)
      | _ => none
    if let .full := retry then
      if !(first.toOption.any fun a => a.2 == .allOutcomes) then return none
    return some (preferRequests Prod.snd combined first (fun _ => kept))

end EsmSplit.Approaches.Operations.BatchSelection.Reached

end

module

public import Operations.LeadingAllocCut
import Operations.LeadingAllocEval
import Operations.LeadingAllocMachine

public section

namespace EsmSplit.Approaches.Operations.LeadingAllocView

open CoreJS CoreJS.LinkedBehavior

/-- A single pre-scan choice for the validator. Both checked continuations
receive the same two aligned source rows and ready state. -/
def leading? {p q : Program} {pair : CheckedProbePair p q} (prep : ScalarSchedule.PreparedSlots pair) :
    Option (CommonValidator.Summary pair) :=
  LeadingAllocCut.summary? ⟨LeadingAllocEval.check?, LeadingAllocMachine.check?⟩ prep

end EsmSplit.Approaches.Operations.LeadingAllocView

end

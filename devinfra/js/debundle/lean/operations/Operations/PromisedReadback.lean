module

public import Operations.PromisedGraph
public import Operations.StepReadback

namespace EsmSplit.Approaches.Operations.PromisedGraph

open CoreJS CoreJS.LinkedBehavior BatchSelection OfferTree

public theorem staged (winner : PromisedWinner s b) {input initial tree w fuel}
    (physical : GraphRealization.Checked input initial (install winner).next tree)
    (source : StartupCompletes (install winner).next.promises s.installed
      (install winner).next.startupDisplay w fuel) :
    StepReadback.Staged (install winner) input tree w fuel :=
  StepReadback.ofChecked (install winner) winner.seen (profile winner ▸ exactFor winner) physical source

end EsmSplit.Approaches.Operations.PromisedGraph

module

public import Operations.LexicalExchange
public import EsmSplit.CoreJS.HostPromise
public import EsmSplit.CoreJS.RegExpFactory

public section

namespace EsmSplit.Approaches.Operations.StableRead

open CoreJS CoreJS.LinkedBehavior

/-- Legacy exact exchanges run only on the actual linked units. -/
def check (ps : List HostPromise) (ready : State World.probe) (a b : List LinkedUnit)
    (plan : Option (List Nat)) :
    Except ExactProjectedSwap.ExchangeRefusal (PLift (∀ w, HostPromise.Worlds ps w → ∀ display n,
      runUnits n a (linkState w display ready) = runUnits n b (linkState w display ready))) := do
  let rule : ExactProjectedSwap.RuleFor (HostPromise.Worlds ps) := fun state pre x y =>
    ExactProjectedSwap.liftRule _ LexicalExchange.check? state pre x y <|>
      RegExpFactory.check? ps state pre x y
  let (_, ⟨runs⟩) ← ExactProjectedSwap.checkScheduleFor rule ready a b plan
  return ⟨runs⟩

end EsmSplit.Approaches.Operations.StableRead

end

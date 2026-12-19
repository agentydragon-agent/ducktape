module

public import EsmSplit.CoreJS.ExactProjectedSwap

namespace EsmSplit.Approaches.Operations.LeadingAllocEval

open CoreJS CoreJS.LinkedBehavior

private def fresh : Expr → Bool
  | .arr [e] => e.literalValue?.isSome
  | .obj [.init (.str key) e] => (key.toString?.any (· != "__proto__")) && e.literalValue?.isSome
  | _ => false

/-- Compare the two actual linked declarations, keeping their occurrence IDs and
environments. A single fixed data field or dense element must have a primitive
value; the peer cannot allocate. The reused local exchange checks ownership,
region sizes and bounded completion before certifying the whole result. -/
public def check? (ready : State World.probe) (a b : LinkedUnit) :
    Option (PLift (ExactProjectedSwap.EqualRuns ready [a,b] [b,a])) := do
  guard (ready.jobs.isEmpty && ready.microtaskErrors.isEmpty)
  let .decl .const x e := a.stmt | none
  let .decl .const y f := b.stmt | none
  guard ((e.literalValue?.isSome && fresh f) || (fresh e && f.literalValue?.isSome))
  let dest ← a.env.vars.lookup x
  let other ← b.env.vars.lookup y
  guard (dest != other && (ready.cellAt dest).isSome && (ready.cellAt other).isSome)
  guard (a.id != b.id && localPivotOk a && localPivotOk b)
  ExactProjectedSwap.checkExchangeWithAppend ready [] a b PLift.up (fun _ => none)

/-- Any unchanged continuation, including a read through a captured cell or a
new allocation, starts with exactly the same state at the original fuel. -/
public theorem withTail {ready a b} (pair : ExactProjectedSwap.EqualRuns ready [a,b] [b,a])
    (tail : List LinkedUnit) :
    ExactProjectedSwap.EqualRuns ready ([a,b] ++ tail) ([b,a] ++ tail) := by
  intro w d n
  simp only [runUnits_append, M.bind_apply, pair w d n]

end EsmSplit.Approaches.Operations.LeadingAllocEval

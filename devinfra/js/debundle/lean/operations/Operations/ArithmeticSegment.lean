module

public import Operations.ArithmeticAudit
public import Operations.AlignedScalarRows

public section

namespace EsmSplit.Approaches.Operations.ArithmeticSegment

open CoreJS CoreJS.LinkedBehavior ArithmeticPlacement AlignedScalarRows

/-- Thread the actual poststate through each lexical declaration. A named
operand may be mutable, but must be initialized at this particular cut. -/
def readBudget? (s : State World.probe) : (us : List LinkedUnit) → Option (Budget s us)
  | [] => some ⟨.empty s, 0, .nil⟩
  | (id, .decl kind x e, env) :: us => do
    let .isTrue lex := (inferInstance : Decidable (kind ≠ .var)) | none
    let ⟨dest, bound⟩ ← (env.vars.lookup x).attach
    let ⟨depth, shape⟩ ← (depth? e).attach
    let a ← MachineProjection.intrinsic? [] s env e
    let next := {s.assign dest a.value with region := 0}
    let rest ← readBudget? next us
    let step : MachineDeclaration.Budget s (id, .decl kind x e, env) :=
      ⟨a.cost+3, next, fun fuel w _ d => by
        have read : MachineProjection.Reads {linkState w d s with region := id+1} env e a.cost a.value :=
          a.derivation.read (by simp [StableIntrinsic.Worlds]) (fun _ _ => rfl)
        exact read.declarationBudget bound (fun h => (lex h).elim) fuel⟩
    return ⟨.prepend step rest.toPrefixBudget, max (depth+1) rest.depth,
      .cons (.decl (.read a.derivation shape) bound lex) rest.rows⟩
  | _ => none

/-- The existing checker handles nested writes. Without one, compare the
two reached traces using the same poststate, depth and machine-cost tests. -/
def compare? (s : State World.probe) (us vs : List LinkedUnit) : Option (PLift (Comparison s us vs)) :=
  ArithmeticPlacement.check? s us vs <|> do
    let l ← readBudget? s us
    let r ← readBudget? s vs
    let ⟨same, runs⟩ ← MachinePrefix.compareBudgets? l.toPrefixBudget r.toPrefixBudget
    if h : l.depth = r.depth then
      return ⟨⟨⟨_, _, l.rows, same.symm ▸ h.symm ▸ r.rows⟩, fun w => runs w trivial⟩⟩
    else none

abbrev ScheduleComparison (pair : CheckedProbePair p q) :=
  Comparison pair.before.ready ((source pair).map (row pair)) ((target pair).map (row pair))

def exactLayout {pair : CheckedProbePair p q} (a : Alignment pair) (c : ScheduleComparison pair) (ps) :
    FixedLayout.Exact ps p q :=
  AlignedScalarRows.exactLayout a (fun w _ d n => c.runs w d n)

theorem checkpoint {pair : CheckedProbePair p q} (a : Alignment pair) (c : ScheduleComparison pair)
    (w : World) (d : Display) (n : Nat) : beforeJobs w d n p = beforeJobs w d n q :=
  AlignedScalarRows.checkpoint a w d n (c.machine w d n)

end EsmSplit.Approaches.Operations.ArithmeticSegment

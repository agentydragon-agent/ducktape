module

public import Operations.CommonArithmetic
public import Operations.BarrierTail
public import Operations.ProjectedSuffix

public section

namespace EsmSplit.Approaches.Operations.CommonValidator

open CoreJS CoreJS.LinkedBehavior ScalarSchedule ArithmeticPlacement ArithmeticAdvance ScheduleFrontier SemanticCut

private def One (s t : Probe) (u : LinkedUnit) : Prop := ∃ b : Budget s [u], b.next = t

/-- One pass in source order. Store the consecutive budget equations in
the proof only; there is no target replay or table of pairs. -/
private def collect (row : Nat → LinkedUnit) (s : Probe) (i : Nat) : (n : Nat) →
    Option (PLift (∃ before : Nat → Probe, before i = s ∧ ∀ j, i ≤ j → j < i+n →
      One (before j) (before (j+1)) (row j)))
  | 0 => some ⟨⟨fun _ => s, rfl, by intros; omega⟩⟩
  | n+1 => do
    let some b := ArithmeticPlacement.singleton? s (row i) | none
    let some ⟨rest⟩ := collect row b.next (i+1) n | none
    return ⟨by
      obtain ⟨before, start, steps⟩ := rest
      refine ⟨fun j => if j = i then s else before j, by simp, ?_⟩
      intro j lo hi
      change One (if j = i then s else before j) (if j+1 = i then s else before (j+1)) (row j)
      by_cases eq : j = i
      · subst j
        rw [ite_eq_left rfl, ite_eq_right (show i+1 ≠ i by omega)]
        exact ⟨b, start.symm⟩
      · rw [ite_eq_right eq, ite_eq_right (show j+1 ≠ i by omega)]
        exact steps j (by omega) (by omega)⟩

/-- Keep the full aligned index. Only the arithmetic prefix needs source
budgets; after it, all footprints are barriers and no pair can be enabled. -/
private theorem prefixCuts {p q} (pair : CheckedProbePair p q) (n : Nat)
    (h : GuardedPlan.Witness pair (ArithmeticCoverage.effects (unitAt pair) n))
    {before : Nat → Probe} (start : before 0 = pair.before.ready)
    (steps : ∀ i, 0 ≤ i → i < 0+n → One (before i) (before (i+1)) (unitAt pair i)) : Cuts h := by
  let row := unitAt pair
  let f := ArithmeticCoverage.effects row n
  let P := Invariant (traceOf before row) (slots pair).rank f
  have all (i) (hi : i < n) := steps i (Nat.zero_le i) (by simpa using hi)
  let budgets := fun i hi => (all i hi).choose
  have next (i) (hi : i < n) := (all i hi).choose_spec
  have advance (i) (hi : i < n) {E} (en : Enabled h.plan.edge E i) : ArithmeticPrefix.Step P E i (row i) :=
    sourceAdvance budgets next hi (ArithmeticCoverage.cover row n before) en
  have pairLaw (i j) (hi : i < n) (hj : j < n) (ind : Independent (f i) (f j))
      {E s} (ei : Enabled h.plan.edge E i) (ej : Enabled h.plan.edge E j) (live : P E s) :
      Comparison s [row i,row j] [row j,row i] := by
    obtain ⟨l,_⟩ := advance i hi ei s live
    obtain ⟨r,_⟩ := advance j hj ej s live
    obtain ⟨a,b,ha,hb,sep⟩ := ind
    exact ArithmeticExchange.comparison l r (ArithmeticCoverage.framed row n ha l)
      (ArithmeticCoverage.framed row n hb r) ⟨a,b,rfl,rfl,sep⟩
  have noEffect (i) (hi : n ≤ i) : h.plan.effect i = none := by
    change ArithmeticCoverage.effects row n i = none
    simp [ArithmeticCoverage.effects, Nat.not_lt.mpr hi]
  have edge (i j) (lt : i < j) (bad : ¬Independent (h.plan.effect i) (h.plan.effect j)) :
      h.plan.edge i j := ⟨lt,.inr bad⟩
  have seed : P (fun _ => False) pair.before.ready := start ▸ ArithmeticAdvance.initial _ _ _
  constructor
  · intro w d k
    refine ⟨BarrierTail.cuts n noEffect edge (fun E => ArithmeticPrefix.Reached P E w d)
      (ArithmeticPrefix.initial seed) ?_ ?_⟩
    · exact fun x hx _ _ _ en => ArithmeticPrefix.evalStep (advance x hx en)
    · rintro i j hi hj _ ind _ _ ei ej ⟨s, live, rfl⟩
      exact (pairLaw i j hi hj ind ei ej live).runs w d k
  · intro w d k
    refine ⟨BarrierTail.cuts n noEffect edge (fun E => ArithmeticPrefix.Reached P E w d)
      (ArithmeticPrefix.initial seed) ?_ ?_⟩
    · exact fun x hx _ _ _ en => ArithmeticPrefix.machineStep (advance x hx en)
    · rintro i j hi hj _ ind _ _ ei ej ⟨s, live, rfl⟩
      exact (pairLaw i j hi hj ind ei ej live).machine w d k

def arithmeticPrefix (pair : CheckedProbePair p q) (n : Nat) : Summary pair :=
  if n = (slots pair).sourceKeys.size then arithmetic pair else
  let row := unitAt pair
  { effect := ArithmeticCoverage.effects row n
    finish := fun h => do
      let some ⟨trace⟩ := collect row pair.before.ready 0 n | throw "missing source arithmetic budget"
      return ⟨by obtain ⟨_, start, steps⟩ := trace; exact prefixCuts pair n h start steps⟩ }

end EsmSplit.Approaches.Operations.CommonValidator

end

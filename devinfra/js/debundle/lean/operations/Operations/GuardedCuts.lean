module

public import Operations.GuardedSeedPair
public import Operations.ScalarSchedule

public section

namespace EsmSplit.Approaches.Operations.GuardedCuts

open CoreJS GuardedSeed ScalarFrames ScheduleFrontier ProjectedSchedule SemanticCut

/-- Occurrences share the resolved seed cell, not necessarily its spelling. -/
inductive Action (src : Addr) : LinkedUnit → Type where
  | literal (cert : Write u) : Action src u
  | copy (id : Nat) (r : Row env x seed) (shared : r.src = src) :
      Action src (unit id env x seed)
  | barrier : Action src u

variable {src : Addr}

@[expose] def Action.effect : Action src u → Effect
  | .literal x => some ⟨[], [ScalarSchedule.key x.cell]⟩
  | .copy _ r _ => some ⟨[ScalarSchedule.key r.src, ScalarSchedule.key r.dest], [ScalarSchedule.key r.dest]⟩
  | .barrier => none

@[expose] def Action.ready (s : State w) (v : Val) : Action src u → Prop
  | .copy _ r _ => Guard r s v
  | _ => True

/-- The mixed exchange lemma is supplied once per runner and budget. -/
@[expose] def Mixed (run : List LinkedUnit → M w Unit) : Prop :=
  ∀ {u env x seed} (lit : Write u) (id : Nat) (r : Row env x seed) {s v}, Guard r s v →
    lit.cell ≠ r.src → lit.cell ≠ r.dest →
    run [u, unit id env x seed] s = run [unit id env x seed, u] s

private structure Laws (run : List LinkedUnit → M w Unit) where
  literals : ∀ {u v} (x : Write u) (y : Write v) (t : State w), x.cell ≠ y.cell →
    run [u,v] t = run [v,u] t
  copies : ∀ {e f x y p q} (a : Row e x p) (b : Row f y q) (i j : Nat) {t v},
    Guard a t v → Guard b t v → a.src = b.src → a.dest ≠ b.dest →
    run [unit i e x p, unit j f y q] t = run [unit j f y q, unit i e x p] t
  mixed : Mixed run

private theorem diamond (laws : Laws run) (x : Action src a) (y : Action src b)
    (ind : Independent x.effect y.effect) (gx : x.ready t v) (gy : y.ready t v) :
    run [a,b] t = run [b,a] t := by
  cases x <;> cases y <;>
    obtain ⟨_, _, hx, hy, rd, wr⟩ := ind <;>
    simp only [Action.effect, reduceCtorEq, Option.some.injEq] at hx hy <;>
    try contradiction
  all_goals cases hx; cases hy
  case literal.literal l r =>
    exact laws.literals l r t (fun h => (wr _ List.mem_cons_self).2 (by simp [h]))
  case literal.copy =>
    exact laws.mixed (by assumption) _ _ gy
      (fun h => rd _ List.mem_cons_self (by simp [h]))
      (fun h => (wr _ List.mem_cons_self).2 (by simp [h]))
  case copy.literal =>
    exact (laws.mixed (by assumption) _ _ gx
      (fun h => (wr _ List.mem_cons_self).1 (by simp [h]))
      (fun h => (wr _ List.mem_cons_self).2 (by simp [h]))).symm
  case copy.copy =>
    exact laws.copies _ _ _ _ gx gy (by grind)
      (fun h => (wr _ List.mem_cons_self).2 (by simp [h]))

/-- The invariant and its preservation belong to the prefix proof. Only enabled
copies must be ready, and only at the state obtained at that cut. -/
structure Prefix (p : Plan) (row : Nat → LinkedUnit) (act : ∀ i, Action src (row i))
    (run : List LinkedUnit → M w Unit) (s : State w) where
  I : (Nat → Prop) → State w → Prop
  initial : I (fun _ => False) s
  step : ∀ i ∈ p.source, ∀ E t t', Enabled p.edge E i → I E t →
    run [row i] t = .ok () t' → I (add E i) t'
  value : (Nat → Prop) → State w → Val
  ready : ∀ i ∈ p.source, ∀ E t, Enabled p.edge E i → I E t → (act i).ready t (value E t)

private def makeCuts (p : Plan) (row : Nat → LinkedUnit) (act : ∀ i, Action src (row i))
    (foot : ∀ i, p.effect i = (act i).effect) (facts : Prefix p row act run s)
    (laws : Laws run) : Cuts p row run s where
  I := facts.I
  initial := facts.initial
  step := facts.step
  pair := by
    intro i hi j hj _ separate E t ei ej inv
    rw [foot i, foot j] at separate
    exact diamond laws _ _ separate (facts.ready i hi E t ei inv) (facts.ready j hj E t ej inv)

variable {w : World} {s : State w}

def evaluator (p : Plan) (row : Nat → LinkedUnit) (act : ∀ i, Action src (row i))
    (foot : ∀ i, p.effect i = (act i).effect) (facts : Prefix p row act (runUnits n) s)
    (mixed : Mixed (runUnits (W := w) n)) : Cuts p row (runUnits n) (s : State w) :=
  makeCuts p row act foot facts ⟨fun {_ _} x y t h => x.evaluator y h n t,
    fun {_ _ _ _ _ _} _ _ i j {_ _} ga gb hs hd => GuardedSeedPair.evaluator ga gb hs hd i j n, mixed⟩

def machine (p : Plan) (row : Nat → LinkedUnit) (act : ∀ i, Action src (row i))
    (foot : ∀ i, p.effect i = (act i).effect) (facts : Prefix p row act (Machine.runUnits n) s)
    (mixed : Mixed (Machine.runUnits (W := w) n)) : Cuts p row (Machine.runUnits n) (s : State w) :=
  makeCuts p row act foot facts ⟨fun {_ _} x y t h => x.machine y h n t,
    fun {_ _ _ _ _ _} _ _ i j {_ _} ga gb hs hd => GuardedSeedPair.machine ga gb hs hd i j n, mixed⟩

end EsmSplit.Approaches.Operations.GuardedCuts

end

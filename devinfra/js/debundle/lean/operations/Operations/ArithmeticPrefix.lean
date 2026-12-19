module

public import Operations.ArithmeticAudit
public import Operations.ProjectedSchedule
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.ArithmeticPrefix

open CoreJS CoreJS.LinkedBehavior ArithmeticPlacement SemanticCut

private def init? (s : State World.probe) (env : Env) : (e : Expr) →
    Option ((v : Val) ×' (t : State World.probe) ×' (cost : Nat) ×' (depth : Nat) ×' Init s env e v t cost depth)
  | .assign (.var x) rhs => do
    let ⟨c, bound⟩ ← (env.vars.lookup x).attach
    match live : s.cellAt c with
    | some ⟨some _, true⟩ =>
      let ⟨depth, shape⟩ ← (depth? rhs).attach
      let a ← MachineProjection.intrinsic? [] s env rhs
      return ⟨_, _, _, max 1 depth+1, .write bound live a.derivation shape⟩
    | _ => none
  | e => do
    let ⟨depth, shape⟩ ← (depth? e).attach
    let a ← MachineProjection.intrinsic? [] s env e
    return ⟨_, _, _, depth, .read a.derivation shape⟩

private theorem initMachine {s env e v t cost depth} (h : Init s env e v t cost depth)
    (w : World) (d : Display) (r : Nat) :
    Machine.Evaluates {linkState w d s with region := r} env e cost v {linkState w d t with region := r} := by
  cases h with
  | read source _ => exact source.read (by simp [StableIntrinsic.Worlds]) (fun _ _ => rfl)
  | @write x c old rhs v cells cost depth bound live source _ =>
    intro k n
    rw [show n+(cost+4) = n+1+cost+3 by omega]
    let a := {linkState w d s with region := r}
    change Machine.run (n+1+cost) (.expr env rhs, .assignPut env (.name x) :: k) a = _
    rw [source.read (s := a) (by simp [StableIntrinsic.Worlds]) (fun _ _ => rfl)]
    change ((Machine.Next.over k <$> Machine.guarded (do writeVar env x v; Machine.give (.val v))) >>=
      Machine.run n) a = _
    simp only [map_eq_pure_bind, Machine.guarded, attempt, M.bind_apply,
      SharedPrefix.writeLive bound (show a.cellAt c = _ from live) v]
    rfl

private theorem declBudget {s t : State World.probe} {env e v cost depth id dest kind x}
    (h : Init s env e v t cost depth) (bound : env.vars.lookup x = some dest)
    (lex : kind ≠ .var) (w : World) (d : Display) (fuel : Nat) :
    CoreJS.inRegion id (Machine.execStmt fuel env (.decl kind x e)) (linkState w d s) =
      if fuel < cost+3 then .fuel else .ok .normal (linkState w d {t.assign dest v with region := 0}) := by
  have atBoundary (k : Nat) :
      CoreJS.inRegion id (Machine.execStmt (k+1+cost+1) env (.decl kind x e)) (linkState w d s) =
        if k = 0 then .fuel else .ok .normal (linkState w d {t.assign dest v with region := 0}) := by
    let a := {linkState w d s with region := id+1}
    let b := {linkState w d t with region := id+1}
    have step : Machine.execStmt (k+1+cost+1) env (.decl kind x e) a =
        (Machine.run (k+1) (.ret (.val v), [.declStmt env kind x]) >>= Machine.Ret.flow?) b := by
      change (Machine.run (k+1+cost) (.expr env e, [.declStmt env kind x]) >>= Machine.Ret.flow?) a = _
      rw [M.bind_apply, initMachine h w d (id+1), ← M.bind_apply]
    have finish : (Machine.run (k+1) (.ret (.val v), [.declStmt env kind x]) : M w Machine.Ret) =
        ((Machine.Next.over [] <$> Machine.guarded (do initVar env x v; Machine.give (.flow .normal))) >>=
          Machine.run k) := by cases kind <;> first | contradiction | rfl
    rw [inRegion_result, step, finish]
    simp only [initVar, bound]
    cases k <;> rfl
  by_cases low : fuel < cost+3
  · rw [ite_eq_left low]
    exact Machine.Suspending.unitStep_fuel_of_le (by omega) (atBoundary 0)
  · rw [ite_eq_right low, show fuel = fuel-(cost+2)+1+cost+1 by omega, atBoundary, ite_eq_right (by omega)]

/-- Check every initializer in the state supplied by the previous declaration. -/
def budget? (s : State World.probe) : (us : List LinkedUnit) → Option (Budget s us)
  | [] => some ⟨.empty s, 0, .nil⟩
  | (id, .decl kind x e, env) :: us => do
    let .isTrue lex := (inferInstance : Decidable (kind ≠ .var)) | none
    let ⟨dest, bound⟩ ← (env.vars.lookup x).attach
    let ⟨v,t,cost,depth,h⟩ ← init? s env e
    let next := {t.assign dest v with region := 0}
    let rest ← budget? next us
    let row : MachineDeclaration.Budget s (id, .decl kind x e, env) :=
      ⟨cost+3, next, fun fuel w _ d => declBudget h bound lex w d fuel⟩
    return ⟨.prepend row rest.toPrefixBudget, max (depth+1) rest.depth, .cons (.decl h bound lex) rest.rows⟩
  | _ => none

/-- Lift a fact indexed by completed occurrences without losing any of the
runtime state. Each runner establishes this invariant from its own normal result. -/
@[expose] def Reached (P : (Nat → Prop) → State World.probe → Prop) (E : Nat → Prop)
    (w : World) (d : Display) (t : State w) := ∃ s, P E s ∧ t = linkState w d s

theorem initial {P s w d} (h : P (fun _ : Nat => False) s) :
    Reached P (fun _ => False) w d (linkState w d s) := ⟨s, h, rfl⟩

/-- In a scanner, discharge this obligation only for source slots enabled at
E. The same probe transition is used at every display, world and fuel. -/
@[expose] def Step (P : (Nat → Prop) → State World.probe → Prop) (E : Nat → Prop) (x : Nat) (row : LinkedUnit) :=
  ∀ s, P E s → ∃ b : Budget s [row], P (add E x) b.next

private theorem liftNormal {P E x w d t u row}
    (next : Step P E x row) (atCut : Reached P E w d t)
    (normal : ∀ s, t = linkState w d s → ∀ b : Budget s [row], u = linkState w d b.next) :
    Reached P (add E x) w d u := by
  obtain ⟨s, hs, eq⟩ := atCut
  obtain ⟨b, hb⟩ := next s hs
  exact ⟨b.next, hb, normal s eq b⟩

theorem evalStep {P E x w d n t u row}
    (next : Step P E x row) (atCut : Reached P E w d t) (hit : runUnits n [row] t = .ok () u) :
    Reached P (add E x) w d u := by
  apply liftNormal next atCut
  rintro s rfl b
  rw [b.rows.eval w d n] at hit
  split at hit <;> cases hit
  rfl

theorem machineStep {P E x w d n t u row}
    (next : Step P E x row) (atCut : Reached P E w d t) (hit : Machine.runUnits n [row] t = .ok () u) :
    Reached P (add E x) w d u := by
  apply liftNormal next atCut
  rintro s rfl b
  rw [b.toPrefixBudget.run n w trivial d] at hit
  split at hit <;> cases hit
  rfl

/-- Package the two budget comparisons at a reached cut. No assumption on
whether this particular inversion itself contains a nested assignment. -/
def compare? (s : State World.probe) (us vs : List LinkedUnit) : Option (PLift (Comparison s us vs)) := do
  let l ← budget? s us
  let r ← budget? s vs
  let ⟨same, runs⟩ ← MachinePrefix.compareBudgets? l.toPrefixBudget r.toPrefixBudget
  if h : l.depth = r.depth then
    return ⟨⟨⟨_, _, l.rows, same.symm ▸ h.symm ▸ r.rows⟩, fun w => runs w trivial⟩⟩
  else none

/-- The planner owes the guard only at enabled slots in its accepted plan.
Both Cuts are built from the same probe laws; no machine budget is substituted
for the evaluator depth. -/
structure Guards (a : ProjectedSchedule.Plan) (row : Nat → LinkedUnit) (start : State World.probe) where
  P : (Nat → Prop) → State World.probe → Prop
  seed : P (fun _ => False) start
  advance : ∀ x ∈ a.source, ∀ E, Enabled a.edge E x → Step P E x (row x)
  exchange : ∀ i ∈ a.source, ∀ j ∈ a.source, a.rank j < a.rank i →
    ScheduleFrontier.Independent (a.effect i) (a.effect j) → ∀ E s,
    Enabled a.edge E i → Enabled a.edge E j → P E s →
    Comparison s [row i,row j] [row j,row i]

def Guards.evalCuts {a row start} (g : Guards a row start) (w : World) (d : Display) (n : Nat) :
    ProjectedSchedule.Cuts a row (runUnits n) (linkState w d start) where
  I := fun E => Reached g.P E w d
  initial := ArithmeticPrefix.initial g.seed
  step := fun x hx E _ _ en cut hit => evalStep (g.advance x hx E en) cut hit
  pair := by
    rintro i hi j hj inv ind E _ ei ej ⟨s, live, rfl⟩
    exact (g.exchange i hi j hj inv ind E s ei ej live).runs w d n

def Guards.machineCuts {a row start} (g : Guards a row start) (w : World) (d : Display) (n : Nat) :
    ProjectedSchedule.Cuts a row (Machine.runUnits n) (linkState w d start) where
  I := fun E => Reached g.P E w d
  initial := ArithmeticPrefix.initial g.seed
  step := fun x hx E _ _ en cut hit => machineStep (g.advance x hx E en) cut hit
  pair := by
    rintro i hi j hj inv ind E _ ei ej ⟨s, live, rfl⟩
    exact (g.exchange i hi j hj inv ind E s ei ej live).machine w d n

end EsmSplit.Approaches.Operations.ArithmeticPrefix

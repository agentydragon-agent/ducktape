module

public import Operations.SharedPrefix
import Operations.MachineWriter

public section

namespace EsmSplit.Approaches.Operations.MachineDeclaration

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

variable {w : World} {s t final : State w} {env : Env} {v : Val}

/-- [BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization)
or [PutValue](https://tc39.es/ecma262/#sec-putvalue) follows the initializer in
its resulting state. Entering the declaration, resuming its frame and returning
cost three more ticks than the expression. -/
private theorem completeWith {e : Expr} {cost : Nat} {kind : DeclKind} {x : Name}
    (rhs : ∀ k n, Machine.run (n + cost) (.expr env e, k) s =
      Machine.run n (.ret (.val v), k) t ∨
      (n < 2 ∧ Machine.run (n + cost) (.expr env e, k) s = .fuel))
    (stored : (if kind == .var then writeVar env x v else initVar env x v) t = .ok () final)
    (fuel : Nat) :
    Machine.execStmt fuel env (.decl kind x e) s =
      if fuel < cost + 3 then .fuel else .ok .normal final := by
  let start := Control.stmt env (.decl kind x e)
  have finish (n : Nat) :
      Machine.run (n+1+cost+1) (start, []) s = Machine.run n (.ret (.flow .normal), []) final := by
    change Machine.run (n+1+cost) (.expr env e, [.declStmt env kind x]) s = _
    rcases rhs [.declStmt env kind x] (n+1) with ok | ⟨small, short⟩
    case inr =>
      have : n = 0 := by omega
      subst n
      exact short
    rw [ok]
    change ((Next.over [] <$> guarded (do
      if kind == .var then writeVar env x v else initVar env x v
      give (.flow .normal))) >>= Machine.run n) t = _
    cases kind <;> simp only [map_eq_pure_bind, guarded, attempt, beq_iff_eq, reduceCtorEq,
      ↓reduceIte, M.bind_apply] at stored ⊢ <;> rw [stored] <;> rfl
  by_cases h : fuel < cost + 3
  · have small := (Suspending.mono (W := w) fuel (0+1+cost+1) (by omega)).run (start, []) s
    have out : Machine.run fuel (start, []) s = .fuel :=
      small.elim id fun eq => eq.trans (finish 0)
    rw [ite_eq_left h, execStmt, M.bind_apply, out]
  · rw [ite_eq_right h, execStmt, M.bind_apply, show fuel = (fuel-(cost+3))+1+1+cost+1 by omega, finish]
    rfl

theorem complete {e : Expr} {cost : Nat} {kind : DeclKind} {x : Name}
    (rhs : ∀ k n, Machine.run (n + cost) (.expr env e, k) s =
      Machine.run n (.ret (.val v), k) t)
    (stored : (if kind == .var then writeVar env x v else initVar env x v) t = .ok () final)
    (fuel : Nat) :
    Machine.execStmt fuel env (.decl kind x e) s =
      if fuel < cost + 3 then .fuel else .ok .normal final :=
  completeWith (fun k n => Or.inl (rhs k n)) stored fuel

/-- Fuel is the absolute machine bound, including the final return. -/
structure BudgetFor (worlds : World → Prop) (s : State World.probe) (u : LinkedUnit) where
  threshold : Nat
  next : State World.probe
  run : ∀ fuel w, worlds w → ∀ d, CoreJS.inRegion u.id (Machine.execStmt fuel u.env u.stmt) (linkState w d s) =
    if fuel < threshold then .fuel else .ok .normal (linkState w d next)

abbrev Budget := BudgetFor (fun _ => True)

def Budget.restrict {s u} (step : Budget s u) (worlds : World → Prop) : BudgetFor worlds s u :=
  ⟨step.threshold, step.next, fun fuel w _ => step.run fuel w trivial⟩

/-- Check the destination once for both expression costs and nested calls.
A var assignment requires a live, writable binding in the post-state. -/
def budgetFromRun? (worlds : World → Prop) (s : State World.probe) (id : Nat) (env : Env) (kind : DeclKind)
    (x : Name) (e : Expr) (threshold : Nat) (v : Val) (t : State World.probe)
    (run : ∀ w, worlds w → ∀ d final,
      (if kind == .var then writeVar env x v else initVar env x v) (linkState w d t) = .ok () final →
      ∀ fuel, Machine.execStmt fuel env (.decl kind x e) (linkState w d {s with region := id+1}) =
        if fuel < threshold then .fuel else .ok .normal final) :
    Option (BudgetFor worlds s (id, .decl kind x e, env)) := do
  let some dest := (env.vars.lookup x).attach | none
  guard (s.cellAt dest.val).isSome
  let stored : Option (PLift (∀ w d,
      (if kind == .var then writeVar env x v else initVar env x v) (linkState w d t) =
        .ok () (linkState w d (t.assign dest.val v)))) :=
    if var : kind = .var then
      match live : t.cellAt dest.val with
      | some ⟨some old, true⟩ => some ⟨by
        intro w d
        rw [var, ite_eq_left (by rfl)]
        exact MachineWriter.writeLive dest.property
          (show (linkState w d t).cellAt dest.val = _ from live) v⟩
      | _ => none
    else some ⟨by
      intro w d
      simp only [beq_iff_eq, var, ↓reduceIte, initVar, dest.property]
      rfl⟩
  let ⟨written⟩ ← stored
  return ⟨threshold, {t.assign dest.val v with region := 0}, by
    intro fuel w hw d
    simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
    rw [show ({linkState w d s with region := id+1} : State w) =
      linkState w d {s with region := id+1} from rfl, run w hw d _ (written w d) fuel]
    by_cases h : fuel < threshold <;> simp only [h, ↓reduceIte] <;> rfl⟩

/-- Turn an expression cost and post-state into a linked declaration. -/
def budgetWithin? (worlds : World → Prop) (s : State World.probe) (id : Nat) (env : Env) (kind : DeclKind)
    (x : Name) (e : Expr) (cost : Nat) (v : Val) (t : State World.probe)
    (rhs : ∀ w, worlds w → ∀ d k n, Machine.run (n+cost) (.expr env e, k) (linkState w d {s with region := id+1}) =
      Machine.run n (.ret (.val v), k) (linkState w d t) ∨
      (n < 2 ∧ Machine.run (n+cost) (.expr env e, k) (linkState w d {s with region := id+1}) = .fuel)) :
    Option (BudgetFor worlds s (id, .decl kind x e, env)) :=
  budgetFromRun? worlds s id env kind x e (cost+3) v t fun w hw d _ stored =>
    completeWith (rhs w hw d) stored

def budgetFor? (worlds : World → Prop) (s : State World.probe) (id : Nat) (env : Env) (kind : DeclKind)
    (x : Name) (e : Expr) (cost : Nat) (v : Val) (t : State World.probe)
    (rhs : ∀ w, worlds w → ∀ d k n, Machine.run (n+cost) (.expr env e, k) (linkState w d {s with region := id+1}) =
      Machine.run n (.ret (.val v), k) (linkState w d t)) :
    Option (BudgetFor worlds s (id, .decl kind x e, env)) :=
  budgetWithin? worlds s id env kind x e cost v t (fun w hw d k n => Or.inl (rhs w hw d k n))

def budget? (s : State World.probe) (id : Nat) (env : Env) (kind : DeclKind)
    (x : Name) (e : Expr) (cost : Nat) (v : Val) (t : State World.probe)
    (rhs : ∀ w d k n, Machine.run (n+cost) (.expr env e, k) (linkState w d {s with region := id+1}) =
      Machine.run n (.ret (.val v), k) (linkState w d t)) :
    Option (Budget s (id, .decl kind x e, env)) :=
  budgetFor? (fun _ => True) s id env kind x e cost v t (fun w _ => rhs w)

/-- An initializer can allocate and capture the current environment. Its
result and cost are independent of the continuation, world and display. -/
structure Initializer (s : State World.probe) (env : Env) (e : Expr) where
  cost : Nat
  value : Val
  next : State World.probe
  run : ∀ w d k n, Machine.run (n+cost) (.expr env e, k) (linkState w d s) =
    Machine.run n (.ret (.val value), k) (linkState w d next)

/-- Enter the unit's region once, then bind the value in the initializer's post-state. -/
def fromInitializer? (s : State World.probe) (id : Nat) (env : Env) (kind : DeclKind)
    (x : Name) (e : Expr) (check : (active : State World.probe) → Option (Initializer active env e)) :
    Option (Budget s (id, .decl kind x e, env)) := do
  let rhs ← check {s with region := id+1}
  budget? s id env kind x e rhs.cost rhs.value rhs.next rhs.run

/-- Use an absolute threshold with the shared prefix checker's eight-tick offset. -/
def Budget.prefixStep? {s : State World.probe} {u : LinkedUnit} (step : Budget s u) (n : Nat) :
    Option {next // SharedPrefix.Step s n u.id u.env u.stmt next} :=
  if fits : step.threshold ≤ n+8 then
    some ⟨step.next, fun w d => (step.run (n+8) w trivial d).trans (ite_eq_right (by omega))⟩
  else none

end EsmSplit.Approaches.Operations.MachineDeclaration

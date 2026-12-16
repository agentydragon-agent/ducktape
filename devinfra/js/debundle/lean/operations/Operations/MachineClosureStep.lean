module

public import Operations.SharedPrefix
import Operations.MachineWriter

public section

namespace EsmSplit.Approaches.Operations.MachineClosureStep

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

variable {w : World} {s t final : State w} {env : Env} {v : Val}

/-- [BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization)
or [PutValue](https://tc39.es/ecma262/#sec-putvalue) follows the initializer in
its resulting state. Entering the declaration, resuming its frame and returning
cost three more ticks than the expression. -/
theorem declaration {e : Expr} {cost : Nat} {kind : DeclKind} {x : Name}
    (rhs : ∀ k n, Machine.run (n + cost) (.expr env e, k) s =
      Machine.run n (.ret (.val v), k) t)
    (stored : (if kind == .var then writeVar env x v else initVar env x v) t = .ok () final)
    (fuel : Nat) :
    Machine.execStmt fuel env (.decl kind x e) s =
      if fuel < cost + 3 then .fuel else .ok .normal final := by
  let start := Control.stmt env (.decl kind x e)
  have finish (n : Nat) :
      Machine.run (n+1+cost+1) (start, []) s = Machine.run n (.ret (.flow .normal), []) final := by
    change Machine.run (n+1+cost) (.expr env e, [.declStmt env kind x]) s = _
    rw [rhs]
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

/-- [OrdinaryFunctionCreate](https://tc39.es/ecma262/#sec-ordinaryfunctioncreate)
saves the captured environment without running the body. The machine consumes
one tick even when creation allocates a self binding and a prototype. -/
theorem expression {f : Func} (made : makeFunc env f f.display s = .ok v t) (k : List Frame) (n : Nat) :
    Machine.run (n+1) (.expr env (.func f), k) s = Machine.run n (.ret (.val v), k) t := by
  change ((Next.over k <$> guarded (do give (.val (← makeFunc env f)))) >>= Machine.run n) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, made]
  rfl

private def Replays {α : Type} (w : World) (d : Display) (m : M World.probe α) (m' : M w α) : Prop :=
  ∀ ⦃s a t⦄, m s = .ok a t → m' (linkState w d s) = .ok a (linkState w d t)

variable {d : Display}

private theorem Replays.bind {α β : Type} {m : M World.probe α} {m' : M w α}
    {f : α → M World.probe β} {f' : α → M w β}
    (first : Replays w d m m') (rest : ∀ a, Replays w d (f a) (f' a)) :
    Replays w d (m >>= f) (m' >>= f') := by
  intro s b t ok
  obtain ⟨a, middle, left, right⟩ := bind_ok ok
  rw [M.bind_apply, first left]
  exact rest a right

private theorem replayPure {α : Type} (a : α) : Replays w d (pure a) (pure a) := by
  intro s v t ok
  cases ok
  rfl

private theorem replayAlloc (o : Obj) : Replays w d (alloc o) (alloc o) := by
  intro s a t ok
  simp only [alloc, linkState] at ok ⊢
  split at ok <;> cases ok <;> rfl

private theorem replayInit (env : Env) (x : Name) (v : Val) :
    Replays w d (initVar env x v) (initVar env x v) := by
  intro s a t ok
  cases found : env.vars.lookup x <;> simp only [initVar, found] at ok ⊢ <;> cases ok <;> rfl

/-- The address and the entire post-allocation store come from the production
allocator. In particular, a named function can shadow a binding in the caller. -/
theorem makeFunc_link (env : Env) (f : Func) {s t : State World.probe}
    (made : makeFunc env f f.display s = .ok v t) (w : World) (d : Display) :
    makeFunc env f f.display (linkState w d s) = .ok v (linkState w d t) := by
  suffices Replays w d (makeFunc env f) (makeFunc env f) from this made
  unfold makeFunc
  refine Replays.bind ?_ fun closed => Replays.bind (replayAlloc _) fun a =>
    Replays.bind ?_ fun _ => Replays.bind ?_ fun _ => replayPure _
  · unfold selfScope
    split
    · simp only [declare, newCells, pure_bind, bind_assoc]
      refine Replays.bind ?_ fun _ => replayPure _
      intro s a t ok
      simp only [newCell, linkState] at ok ⊢
      split at ok <;> cases ok <;> rfl
    · exact replayPure _
  · split
    · unfold addPrototype
      refine Replays.bind (replayAlloc _) fun _ => ?_
      intro s v t ok
      simp only [initializeObj, linkState] at ok ⊢
      split at ok <;> rename_i h <;> simp only [h, ↓reduceIte] <;> cases ok <;> rfl
    · exact replayPure _
  · unfold initSelf
    split
    · exact replayInit _ _ _
    · exact replayPure _

/-- Fuel is the absolute machine bound, including the final return. -/
structure Budget (s : State World.probe) (u : LinkedUnit) where
  threshold : Nat
  next : State World.probe
  run : ∀ fuel w d, CoreJS.inRegion u.id (Machine.execStmt fuel u.env u.stmt) (linkState w d s) =
    if fuel < threshold then .fuel else .ok .normal (linkState w d next)

/-- Turn an expression cost and post-state into a linked step. Check that
the destination existed before the expression ran. A var assignment also
requires a live, writable binding in the post-state. -/
def declarationBudget? (s : State World.probe) (id : Nat) (env : Env) (kind : DeclKind)
    (x : Name) (e : Expr) (cost : Nat) (v : Val) (t : State World.probe)
    (rhs : ∀ w d k n, Machine.run (n+cost) (.expr env e, k) (linkState w d {s with region := id+1}) =
      Machine.run n (.ret (.val v), k) (linkState w d t)) :
    Option (Budget s (id, .decl kind x e, env)) := do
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
  return ⟨cost+3, {t.assign dest.val v with region := 0}, by
    intro fuel w d
    simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
    rw [show ({linkState w d s with region := id+1} : State w) =
      linkState w d {s with region := id+1} from rfl, declaration (rhs w d) (written w d)]
    by_cases h : fuel < cost+3 <;> simp only [h, ↓reduceIte] <;> rfl⟩

/-- A function-expression declaration uses the exact allocation and captured
addresses from makeFunc. Its body need not belong to the prefix fragment. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (Budget s u)
  | (id, .decl kind x (.func f), env) =>
    match made : makeFunc env f f.display {s with region := id+1} with
    | .ok v t => declarationBudget? s id env kind x (.func f) 1 v t fun w d =>
        expression (makeFunc_link env f made w d)
    | _ => none
  | _ => none

def prefixStep? (s : State World.probe) (n : Nat) (u : LinkedUnit) :
    Option {next // SharedPrefix.Step s n u.id u.env u.stmt next} := do
  let step ← check? s u
  if fits : step.threshold ≤ n+8 then
    return ⟨step.next, fun w d => (step.run (n+8) w d).trans (ite_eq_right (by omega))⟩
  else none

end EsmSplit.Approaches.Operations.MachineClosureStep

module

public import Operations.ArithmeticAudit
public import EsmSplit.CoreJS.BindingUpdate
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.ArithmeticFrame

open CoreJS CoreJS.LinkedBehavior ArithmeticPlacement

/-- Only a certified row gives meaning to these addresses. In particular
an unsupported expression with an empty list is not a certified closed read. -/
@[expose] def operands (env : Env) : Expr → List Addr
  | .num _ => []
  | .var x => (env.vars.lookup x).toList
  | .binary _ l r => operands env l ++ operands env r
  | .assign (.var _) rhs => operands env rhs
  | _ => []

@[expose] def inner (env : Env) : Expr → List Addr
  | .assign (.var x) _ => (env.vars.lookup x).toList
  | _ => []

@[expose] def reads : LinkedUnit → List Addr
  | (_, .decl _ _ e, env) => operands env e
  | _ => []

@[expose] def writes : LinkedUnit → List Addr
  | (_, .decl _ x e, env) => inner env e ++ (env.vars.lookup x).toList
  | _ => []

abbrev Agree (t s : State World.probe) (cells : List Addr) := ∀ c ∈ cells, t.cellAt c = s.cellAt c

private theorem moveRead {s t : State World.probe} {env e v cs k depth}
    (h : MachineProjection.Derivation [] s env e v cs k) (shape : depth? e = some depth)
    (same : Agree t s (operands env e)) : MachineProjection.Derivation [] t env e v cs k := by
  induction h generalizing depth with
  | literal lit => exact .literal lit
  | named bound live => exact .named bound ((same _ (by simp [operands, bound])).trans live)
  | direct mem _ => simp at mem
  | @binary a b x y op v l r i j left right ok ihl ihr =>
    cases ha : depth? a with
    | none => simp [depth?, ha] at shape
    | some da =>
      cases hb : depth? b with
      | none => simp [depth?, ha, hb] at shape
      | some db => exact .binary
          (ihl ha (fun c hc => same c (List.mem_append_left _ hc)))
          (ihr hb (fun c hc => same c (List.mem_append_right _ hc))) ok
  | conditional => simp [depth?] at shape

private theorem noInner {e depth} (env : Env) (shape : depth? e = some depth) : inner env e = [] := by
  cases e <;> first | rfl | simp [depth?] at shape

/-- A nested assignment gives the same value to its target and to the
declaration capturing the expression. Preserve the order and any aliases. -/
@[expose] def post (s : State World.probe) (cs : List Addr) (v : Val) : State World.probe :=
  {cs.foldl (fun st c => st.assign c v) s with region := 0}

structure Replay (s t : State World.probe) (u : LinkedUnit) (last : State World.probe) where
  budget : Budget t [u]
  value : Val
  reference : last = post s (writes u) value
  result : budget.next = post t (writes u) value
  guard : Agree t s (reads u ++ writes u)

private theorem sameCell {s t : State World.probe} {c} (same : t.cellAt c = s.cellAt c)
    (xs : List Addr) (v : Val) : (post t xs v).cellAt c = (post s xs v).cellAt c := by
  induction xs generalizing s t with
  | nil => exact same
  | cons a xs ih =>
    apply ih
    by_cases eq : c = a
    · subst a; simp [State.cellAt_assign_self, same]
    · simpa only [State.cellAt_assign_other _ _ _ _ eq] using same

private theorem otherCell (s : State World.probe) (xs : List Addr) (v : Val) {c}
    (away : c ∉ xs) : (post s xs v).cellAt c = s.cellAt c := by
  induction xs generalizing s with
  | nil => rfl
  | cons a xs ih =>
    have rest := ih (s.assign a v) (fun h => away (List.mem_cons_of_mem _ h))
    exact rest.trans (s.cellAt_assign_other a v c (fun h => away (h ▸ List.mem_cons_self)))

theorem Replay.written {s t u last} (r : Replay s t u last) (c) (hit : c ∈ writes u) :
    r.budget.next.cellAt c = last.cellAt c := by
  rw [r.result, r.reference]
  exact sameCell (r.guard c (List.mem_append_right _ hit)) _ _

theorem Replay.unchanged {s t u last} (r : Replay s t u last) (c) (away : c ∉ writes u) :
    r.budget.next.cellAt c = t.cellAt c := by
  rw [r.result]
  exact otherCell _ _ _ away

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

private def single {s mid : State World.probe} {env e v cost depth id dest kind x}
    (h : Init s env e v mid cost depth) (bound : env.vars.lookup x = some dest) (lex : kind ≠ .var) :
    Budget s [(id,.decl kind x e,env)] :=
  let next := {mid.assign dest v with region := 0}
  let step : MachineDeclaration.Budget s (id,.decl kind x e,env) :=
    ⟨cost+3, next, fun n w _ d => declBudget h bound lex w d n⟩
  ⟨.prepend step (.empty next), max (depth+1) 0, .cons (.decl h bound lex) .nil⟩

private theorem replayRow {s u last depth} (h : Row s u last depth) (t : State World.probe)
    (same : Agree t s (reads u ++ writes u)) : Nonempty (Replay s t u last) := by
  cases h with
  | @decl env e v mid cost depth id dest kind x init bound lex =>
    have ops := fun c (hc : c ∈ operands env e) => same c (List.mem_append_left _ hc)
    cases init with
    | read src shape =>
      let b := single (id := id) (.read (moveRead src shape ops) shape) bound lex
      exact ⟨⟨b, _, by simp [writes, noInner env shape, bound, post],
        by simp [b, single, writes, noInner env shape, bound, post], same⟩⟩
    | @write name cell old rhs v cs cost depth linked live src shape =>
      have atCell := same cell (by simp [reads, writes, inner, linked])
      let b := single (id := id) (.write linked (atCell.trans live) (moveRead src shape ops) shape) bound lex
      exact ⟨⟨b, _, by simp [writes, inner, linked, bound, post],
        by simp [b, single, writes, inner, linked, bound, post], same⟩⟩

private theorem one {s u last d} (h : Rows s [u] last d) : ∃ k, Row s u last k := by
  cases h with
  | cons row tail => cases tail; exact ⟨_,row⟩

/-- Transport the derivation inside any checked singleton budget. Matching
the original operand records preserves the value, and matching both write
destinations preserves the updated records, including mutability. -/
theorem replay {s u} (b : Budget s [u]) (t : State World.probe)
    (same : Agree t s (reads u ++ writes u)) : Nonempty (Replay s t u b.next) := by
  obtain ⟨_,h⟩ := one b.rows
  exact replayRow h t same

/-- A trace from an existing checker can also be used directly, without
extracting computational data from its proof. -/
theorem replayRows {s u last d} (h : Rows s [u] last d) (t : State World.probe)
    (same : Agree t s (reads u ++ writes u)) : Nonempty (Replay s t u last) := by
  obtain ⟨_,h⟩ := one h
  exact replayRow h t same

end EsmSplit.Approaches.Operations.ArithmeticFrame

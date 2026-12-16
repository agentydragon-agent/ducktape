module

public import Operations.MachineDeclaration
import Operations.MachineWriter

public section

namespace EsmSplit.Approaches.Operations.MachineAssignment

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineDeclaration MachineProjection

variable {w : World} {s : State w} {env : Env} {dst : Addr} {x : Name} {old rhs value : Val}

private def expression (x : Name) (e : Expr) : Option BinOp → Expr
  | none => .assign (.var x) e
  | some op => .assignOp (.var x) op e

private def operation (call : Call w) (old rhs : Val) : Option BinOp → M w Val
  | none => pure rhs
  | some op => applyBinary call op old rhs

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
for Number results without conversion hooks, and concatenation of two
strings. Simple assignment passes the literal through unchanged. -/
private def result? : (old rhs : Val) → (op : Option BinOp) →
    Option {v : Val // ∀ {w : World} (call : Call w), operation call old rhs op = pure v}
  | _, rhs, none => some ⟨rhs, fun _ => rfl⟩
  | .str a, .str b, some .add => some ⟨.str (a ++ b), fun _ => rfl⟩
  | old, rhs, some op => do
    if direct : objectAddition op old rhs = false then
      match hit : binop op old rhs with
      | .ok (.num n) =>
        return ⟨.num n, by
          intro w call
          simp only [operation, applyBinary, direct, Bool.false_eq_true, ↓reduceIte, binop_numericResult hit w.hostObject]
          rfl⟩
      | _ => none
    else none

/-- Simple and compound assignments complete [PutValue](https://tc39.es/ecma262/#sec-putvalue)
after six ticks, including GetValue on the compound path. -/
private theorem store {e : Expr} {op : Option BinOp}
    (linked : env.vars.lookup x = some dst) (live : s.cellAt dst = some ⟨some old, true⟩)
    (lit : e.literalValue? = some rhs)
    (result : ∀ call : Call w, operation call old rhs op = pure value) (n : Nat) :
    Machine.run (n+6) (.stmt env (.expr (expression x e op)), []) s =
      Machine.run n (.ret (.val value), [.exprStmt]) (s.assign dst value) := by
  have put := MachineWriter.put linked live value [.exprStmt] n
  have literal := Reads.literal (s := s) (env := env) lit
  cases op with
  | none =>
    have eq : rhs = value := by
      have eq := congrFun (result (Machine.call n)) s
      exact (Res.ok.inj eq).1
    subst rhs
    exact (literal _ (n+1)).trans put
  | some op =>
    have read : readVar env x s = .ok old s := by
      simp only [readVar, linked, M.bind_apply, getState, live]
      rfl
    let next (v : Val) : Next := (.expr env e, [.assignOpRhs env (.name x) op v])
    change ((Next.over [.exprStmt] <$> guarded (readVar env x >>= fun v => pure (next v))) >>=
      Machine.run (n+2)) s = _
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, read]
    change Machine.run (n+2) (.expr env e, [.assignOpRhs env (.name x) op old, .exprStmt]) s = _
    rw [literal _ (n+1)]
    change ((Next.over [.exprStmt] <$> guarded (do
      let v ← operation (Machine.call n) old rhs (some op)
      writeVar env x v
      give (.val v))) >>= Machine.run n) s = _
    rw [result, pure_bind]
    exact put

/-- The assignment target is resolved in the unit's linked environment.
The final two transitions discard the assigned value and return. -/
private def budget? (s : State World.probe) (id : Nat) (env : Env) (x : Name) (e : Expr) (op : Option BinOp) :
    Option (Budget s (id, .expr (expression x e op), env)) := do
  let some ⟨rhs, lit⟩ := e.literalValue?.attach | none
  let some ⟨dst, linked⟩ := (env.vars.lookup x).attach | none
  match live : s.cellAt dst with
  | some ⟨some old, true⟩ =>
    let ⟨v, result⟩ ← result? old rhs op
    return ⟨8, {s.assign dst v with region := 0}, by
      intro fuel w _ d
      simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result,
        Machine.execStmt, M.bind_apply]
      let active := {linkState w d s with region := id+1}
      have cell : active.cellAt dst = some ⟨some old, true⟩ := live
      have run := store linked cell lit result
      by_cases small : fuel < 8
      · have lower := (Suspending.mono (W := w) fuel 7 (by omega)).run
          (.stmt env (.expr (expression x e op)), []) active
        have out : Machine.run fuel (.stmt env (.expr (expression x e op)), []) active = .fuel :=
          lower.elim _root_.id fun eq => eq.trans (run 1)
        rw [out, ite_eq_left small]
      · rw [ite_eq_right small, show fuel = (fuel-8)+2+6 by omega, run]
        rfl⟩
  | _ => none

def check? (s : State World.probe) : (u : LinkedUnit) → Option (Budget s u)
  | (id, .expr (.assign (.var x) e), env) => budget? s id env x e none
  | (id, .expr (.assignOp (.var x) op e), env) => budget? s id env x e (some op)
  | _ => none

end EsmSplit.Approaches.Operations.MachineAssignment

end

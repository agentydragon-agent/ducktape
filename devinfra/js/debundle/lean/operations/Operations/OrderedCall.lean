module

public import Operations.MachineScopeCall

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedCall

open CoreJS CoreJS.Machine MachineScope

variable {w : World} {e e' : Env}

open OrderedGlobalRead (Returns Immediate)

private theorem direct {f : Expr} {args : List Expr}
    (callee : Immediate e e' f)
    (argv : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x) :
    SameExpr w e e' (.call f args) := by
  refine SameExpr.call (fun ret => callee.eval ret) ?_
  rcases argv with rfl | ⟨x, rfl, same⟩
  · exact SameArgs.nil
  · exact SameArgs.cons rfl (fun ret => Immediate.eval (.named same) ret) SameArgs.nil

private theorem branch {t : Stmt}
    (body : ∀ n, (Machine.run true n (.stmt e t, []) : M w Ret) =
      Machine.run true n (.stmt e' t, [])) :
    Returns w [.iteTest e t (.block [])] [.iteTest e' t (.block [])] := by
  constructor
  · intro n v
    cases n with
    | zero => rfl
    | succ n =>
      let choose (env : Env) (b : Except Abort Bool) : M w Ret :=
        Next.over [] <$> guarded (do
          if ← lift b then pure (.stmt env t, []) else pure (.stmt env (.block []), []))
          >>= Machine.run true n
      change choose e (toBoolean v w.hostObject) = choose e' (toBoolean v w.hostObject)
      cases toBoolean v w.hostObject with
      | error err => cases err <;> rfl
      | ok b =>
        cases b
        · change (Machine.run true n (.stmt e (.block []), []) : M w Ret) =
            Machine.run true n (.stmt e' (.block []), [])
          match n with
          | 0 | 1 | _+2 => rfl
        · exact body n
  · intro n v; cases n <;> rfl

private theorem guardNot {x : Name} (test : e.vars.lookup x = e'.vars.lookup x)
    {t : Stmt} (body : ∀ n, (Machine.run true n (.stmt e t, []) : M w Ret) =
      Machine.run true n (.stmt e' t, [])) (n : Nat) :
    (Machine.run true (n+2) (.stmt e (.ite (.unary .not (.var x)) t (.block [])), []) : M w Ret) =
      Machine.run true (n+2) (.stmt e' (.ite (.unary .not (.var x)) t (.block [])), []) := by
  let stack (env : Env) := [Frame.iteTest env t (.block [])]
  apply Immediate.eval (w := w) (k := .unaryOperand .not :: stack e) (l := .unaryOperand .not :: stack e')
    (.named test) _ n
  have ret := branch body
  constructor
  · intro m v
    cases m with
    | zero => rfl
    | succ m =>
      exact OrderedGlobalRead.resumeRead (do lift (unop (← getState) .not v))
        (stack e) (stack e') m (ret.value m) (ret.raised m)
  · intro m v
    cases m with
    | zero => rfl
    | succ m => exact ret.raised m v

def simple : List Expr → Bool
  | [] | [.var _] => true
  | _ => false

private theorem inputs {args : List Expr} (ok : simple args = true)
    (same : ∀ x ∈ freeExprs args, e.vars.lookup x = e'.vars.lookup x) :
    args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x := by
  unfold simple at ok
  split at ok
  · exact .inl rfl
  · exact .inr ⟨_, rfl, same _ (by simp [freeExprs, Expr.free])⟩
  · contradiction

theorem declaration {x f : Name} {args : List Expr}
    (dest : e.vars.lookup x = e'.vars.lookup x)
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (argv : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x)
    (kind : DeclKind) (n : Nat) :
    (Machine.execStmt true (n+2) e (.decl kind x (.call (.var f) args)) : M w Flow) =
      Machine.execStmt true (n+2) e' (.decl kind x (.call (.var f) args)) :=
  OrderedGlobalRead.initializeDecl dest kind n (direct (.named callee) argv)

private theorem expression {f : Name} {args : List Expr}
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (argv : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x)
    (n : Nat) :
    (Machine.run true n (.stmt e (.expr (.call (.var f) args)), []) : M w Ret) =
      Machine.run true n (.stmt e' (.expr (.call (.var f) args)), []) := by
  cases n with
  | zero => rfl
  | succ n =>
    apply direct (k := [.exprStmt]) (l := [.exprStmt]) (.named callee) argv _ n
    exact ⟨fun _ _ => rfl, fun _ _ => rfl⟩

/-- The conditional statement can skip the call without reading its inputs.
MachineScope handles unguarded calls in declarations and expressions. -/
def supported : Stmt → Bool
  | .ite (.unary .not (.var _)) (.expr (.call (.var _) args)) (.block []) => simple args
  | _ => false

theorem same {stmt : Stmt} (agree : Agree stmt.free e e') (ok : supported stmt = true) (n : Nat) :
    (Machine.execStmt true (n+2) e stmt : M w Flow) = Machine.execStmt true (n+2) e' stmt := by
  unfold supported at ok
  split at ok
  · unfold Machine.execStmt
    apply M.bind_congr _ (fun _ => rfl)
    exact guardNot (agree.vars _ (by simp [Stmt.free, Expr.free]))
      (expression (agree.vars _ (by simp [Stmt.free, Expr.free]))
        (inputs ok fun x hx => agree.vars x (by simp [Stmt.free, Expr.free, hx]))) n
  · contradiction

end EsmSplit.Approaches.Operations.OrderedCall

end

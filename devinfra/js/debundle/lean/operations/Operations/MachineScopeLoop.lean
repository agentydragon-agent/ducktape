module

public import Operations.MachineScope

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineScope

open CoreJS CoreJS.Machine

variable {w : World} {e e' : Env} {k l : List Frame} {init test update body : Expr}

/-- An await statement can pause before entering its expression. -/
def enters : Expr → Bool
  | .prim (.await _) _ => false
  | _ => true

theorem enterExpr (a : Expr) (h : enters a = true) (env : Env) (k : List Frame) (n : Nat) :
    (Machine.run true (n+1) (.stmt env (.expr a), k) : M w Ret) =
      Machine.run true n (.expr env a, .exprStmt :: k) := by
  cases a <;> try rfl
  case prim p es => cases p <;> first | rfl | contradiction

/-- A normal expression statement runs the update before returning to
the test. Either throw unwinds the remaining frames without another turn. -/
private theorem iteration
    (raised : ∀ m t, (Machine.run true m (.raise t, k) : M w Ret) = Machine.run true m (.raise t, l))
    (hu : ScopedAt update) (hb : ScopedAt body) (start : enters body = true)
    (atUpdate : Agree update.free e e') (atBody : Agree body.free e e') (n : Nat)
    (next : ∀ j, j < n →
      (Machine.run true j (.loop e [] test update (.expr body) false, k) : M w Ret) =
        Machine.run true j (.loop e' [] test update (.expr body) false, l)) :
    (Machine.run true n (.stmt e (.expr body), .loopBody e [] test update (.expr body) false :: k) : M w Ret) =
      Machine.run true n (.stmt e' (.expr body), .loopBody e' [] test update (.expr body) false :: l) := by
  cases n with
  | zero => rfl
  | succ m =>
    rw [enterExpr body start, enterExpr body start]
    apply hb atBody
    · intro i hi result
      match i with
      | 0 | 1 => rfl
      | i+2 =>
        apply hu atUpdate (k := .loopUpdate e [] test update (.expr body) false :: k)
          (l := .loopUpdate e' [] test update (.expr body) false :: l) i
        · intro j hj val
          cases j with
          | zero => rfl
          | succ j => exact next j (by omega)
        · intro j _ err
          cases j with
          | zero => rfl
          | succ j => exact raised j err
    · intro i _ err
      match i with
      | 0 | 1 => rfl
      | i+2 => exact raised i err

/-- [ForBodyEvaluation](https://tc39.es/ecma262/#sec-forbodyevaluation)
with an expression statement body and no per-iteration bindings.
The step bound decreases even if no iteration terminates normally. -/
private theorem turns
    (done : ∀ m, (Machine.run true m (.ret (.flow .normal), k) : M w Ret) =
      Machine.run true m (.ret (.flow .normal), l))
    (raised : ∀ m t, (Machine.run true m (.raise t, k) : M w Ret) = Machine.run true m (.raise t, l))
    (ht : ScopedAt test) (hu : ScopedAt update) (hb : ScopedAt body)
    (start : enters body = true) (atTest : Agree test.free e e') (atUpdate : Agree update.free e e')
    (atBody : Agree body.free e e') (n : Nat) :
    (Machine.run true n (.loop e [] test update (.expr body) false, k) : M w Ret) =
      Machine.run true n (.loop e' [] test update (.expr body) false, l) := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    cases n with
    | zero => rfl
    | succ n =>
      apply ht atTest (k := .loopTest e [] test update (.expr body) false :: k)
        (l := .loopTest e' [] test update (.expr body) false :: l) n
      · intro m hm v
        cases m with
        | zero => rfl
        | succ m =>
          let branch (env : Env) : M w Next := do
            if ← lift (toBoolean v w.hostObject) then
              pure (.stmt env (.expr body), [.loopBody env [] test update (.expr body) false])
            else give (.flow .normal)
          change (Next.over k <$> guarded (branch e) >>= Machine.run true m) =
            (Next.over l <$> guarded (branch e') >>= Machine.run true m)
          funext s
          simp only [branch, map_eq_pure_bind, guarded, attempt, M.bind_apply]
          cases (lift (toBoolean v w.hostObject) : M w Bool) s with
          | ok choice t =>
            cases choice with
            | false => exact congrFun (done m) t
            | true =>
              exact congrFun (iteration raised hu hb start atUpdate atBody m
                (fun j hj => ih j (by omega))) t
          | throw err t => exact congrFun (raised m err) t
          | _ => rfl
      · intro m _ err
        cases m with
        | zero => rfl
        | succ m => exact raised m err

private theorem noLex (a : Expr) (h : enters a = true) : lexDecls [.expr a] = [] := by
  cases a <;> try rfl
  case prim p es => cases p <;> first | rfl | contradiction

/-- [The for Statement](https://tc39.es/ecma262/#sec-for-statement)
with an expression initializer and body. No loop-local declarations:
CreatePerIterationEnvironment has no bindings to copy. -/
theorem loop (hi : ScopedAt init) (ht : ScopedAt test) (hu : ScopedAt update) (hb : ScopedAt body)
    (si : enters init = true) (sb : enters body = true)
    (agree : Agree (Stmt.loop [.expr init] test update (.expr body) false).free e e')
    (done : ∀ m, (Machine.run true m (.ret (.flow .normal), k) : M w Ret) =
      Machine.run true m (.ret (.flow .normal), l))
    (raised : ∀ m t, (Machine.run true m (.raise t, k) : M w Ret) = Machine.run true m (.raise t, l))
    (n : Nat) :
    (Machine.run true n (.stmt e (.loop [.expr init] test update (.expr body) false), k) : M w Ret) =
      Machine.run true n (.stmt e' (.loop [.expr init] test update (.expr body) false), l) := by
  have start (env : Env) (stack : List Frame) (m : Nat) :
      (Machine.run true (m+1) (.stmt env (.loop [.expr init] test update (.expr body) false), stack) :
        M w Ret) = Machine.run true m (.stmts env [.expr init],
           .loopInit env [.expr init] test update (.expr body) false :: stack) := by
    have block : (enterBlock env [.expr init] : M w Env) = pure env := by
      unfold enterBlock
      rw [noLex init si]
      rfl
    simp only [Machine.run, Config.stop?, Config.finished?, Config.pause?, step, enter, block]
    rfl
  simp [Stmt.free, lexNames, noLex init si, freeStmts] at agree
  cases n with
  | zero => rfl
  | succ n =>
    rw [start, start]
    let rest (env : Env) (stack : List Frame) : List Frame :=
      .stmtsRest env [] :: .loopInit env [.expr init] test update (.expr body) false :: stack
    match n with
    | 0 | 1 => rfl
    | n+2 =>
      change (Machine.run true (n+1) (.stmt e (.expr init), rest e k) : M w Ret) =
        Machine.run true (n+1) (.stmt e' (.expr init), rest e' l)
      rw [enterExpr init si, enterExpr init si]
      apply hi (agree.mono fun x hx => by simp [hx])
      · intro m _ v
        match m with
        | 0 | 1 | 2 | 3 => rfl
        | m+4 =>
          let fresh := (lexDecls [.expr init]).filterMap
            (fun (x, mutable) => if mutable then some x else none)
          let finish (env : Env) (stack : List Frame) (xs : List Name) : M w Ret :=
            Next.over stack <$> guarded (do
              pure (.loop (← copyBindings env xs) xs test update (.expr body) false, []))
              >>= Machine.run true m
          change finish e k fresh = finish e' l fresh
          have empty : fresh = [] := by unfold fresh; rw [noLex init si]; rfl
          rw [empty]
          exact turns done raised ht hu hb sb (agree.mono fun x hx => by simp [hx])
            (agree.mono fun x hx => by simp [hx]) (agree.mono fun x hx => by simp [hx]) m
      · intro m _ err
        match m with
        | 0 | 1 | 2 => rfl
        | m+3 => exact raised m err

end EsmSplit.Approaches.Operations.MachineScope

end

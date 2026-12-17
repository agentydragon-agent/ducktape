module

public import EsmSplit.CoreJS.MachineExpression

@[expose] public section

/-! A retained method can throw before a later capture is read. Check the
callee and argument reads in the method's live environment. -/

namespace CoreJS.UndefinedCall

open Machine

/-- A variable argument costs three steps down to the remaining arguments
and one step back through argTail. No property of its value is read. -/
private theorem arguments {env : Env} {s : State w} (names : List Name)
    (reads : ∀ x ∈ names, ∃ v, readVar env x s = .ok v s) :
    ∃ vs, ∀ (k : List Frame) (fuel : Nat),
      run fuel (.args env (names.map Expr.var), k) s =
        run (fuel - (4 * names.length + 1)) (.ret (.vals vs), k) s := by
  induction names with
  | nil =>
    refine ⟨[], fun k fuel => ?_⟩
    cases fuel <;> rfl
  | cons x xs ih =>
    obtain ⟨v, read⟩ := reads x List.mem_cons_self
    obtain ⟨vs, tail⟩ := ih (fun y hy => reads y (List.mem_cons_of_mem _ hy))
    refine ⟨v :: vs, fun k fuel => ?_⟩
    simp only [List.length_cons, List.map_cons]
    match fuel with
    | 0 | 1 => rw [Nat.sub_eq_zero_of_le (by omega)]; rfl
    | n + 2 =>
      change run (n + 1) (.expr env (.var x), .argHead env false (xs.map Expr.var) :: k) s = _
      rw [Evaluates.named read]
      cases n with
      | zero => rw [Nat.sub_eq_zero_of_le (by omega)]; rfl
      | succ n =>
        change run n (.args env (xs.map Expr.var), .argTail [v] :: k) s = _
        rw [tail, show n + 3 - (4 * (xs.length + 1) + 1) = n - (4 * xs.length + 1) - 1 by omega]
        cases n - (4 * xs.length + 1) with
        | zero => rfl
        | succ m =>
          rw [Machine.run, show Config.stop? (W := w) (.ret (.vals vs), .argTail [v] :: k) = none by
            cases vs with
            | nil => rfl
            | cons _ ys => cases ys <;> rfl]
          rfl

/-- The call step and one nested dispatch tick are required to reach
raiseType. A throw then needs two unwinds and a terminal step; a model
stop (e.g. a missing allocation row) bypasses those continuations. -/
def failure (s : State w) : Nat → Res w Ret
  | 0 | 1 => .fuel
  | 2 | 3 =>
    match Error.raiseType "not a function" s with
    | .throw .. => .fuel
    | other => other
  | _ + 4 => Error.raiseType "not a function" s

private theorem dispatch (s : State w) (env : Env) (kind : DeclKind)
    (pattern : BindingPattern) (tail : List Stmt) (vs : List Val) (fuel : Nat) :
    run fuel (.ret (.vals vs),
      [.callArgs .undef .undef, .bindStmt env kind pattern, .stmtsRest env tail]) s =
      failure s fuel := by
  cases fuel with
  | zero => rfl
  | succ fuel =>
    rw [Machine.run, show Config.stop? (W := w) (.ret (.vals vs),
      [.callArgs .undef .undef, .bindStmt env kind pattern, .stmtsRest env tail]) = none by
        cases vs with
        | nil => rfl
        | cons _ ys => cases ys <;> rfl]
    cases fuel with
    | zero => rfl
    | succ n =>
      change ((Next.over [.bindStmt env kind pattern, .stmtsRest env tail] <$>
        guarded (do give (.val (← Error.raiseType "not a function")))) >>= run (n + 1)) s = _
      simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
      match n with
      | 0 | 1 | n + 2 =>
        cases hp : Error.prototype? w.errorRealm (some .type) <;>
          cases row : s.heap[s.region]? <;>
          simp only [failure, Error.raiseType, Error.raiseNative, hp, M.bind_apply, alloc, row,
            throwVal, throwErr] <;> rfl

/-- The binding pattern and the suffix are never reached. Five steps
enter the statement and call and read the callee, then the argument
list supplies the values to the pending call. -/
private theorem bind_run {env : Env} {s : State w} {callee : Name} {names : List Name}
    (undef : readVar env callee s = .ok .undef s)
    (reads : ∀ x ∈ names, ∃ v, readVar env x s = .ok v s)
    (kind : DeclKind) (pattern : BindingPattern) (tail : List Stmt) (fuel : Nat) :
    run fuel (.stmts env (.bind kind pattern (.call (.var callee) (names.map Expr.var)) :: tail), []) s =
      failure s (fuel - (4 * names.length + 6)) := by
  match fuel with
  | 0 | 1 | 2 | 3 => rw [Nat.sub_eq_zero_of_le (by omega)]; rfl
  | n + 4 =>
    change run (n + 1) (.expr env (.var callee), [.callCallee env (names.map Expr.var),
      .bindStmt env kind pattern, .stmtsRest env tail]) s = _
    rw [Evaluates.named undef]
    cases n with
    | zero => rw [Nat.sub_eq_zero_of_le (by omega)]; rfl
    | succ n =>
      obtain ⟨vs, args⟩ := arguments names reads
      change run n (.args env (names.map Expr.var), [.callArgs .undef .undef,
        .bindStmt env kind pattern, .stmtsRest env tail]) s = _
      rw [args, dispatch]
      congr 1
      omega

theorem bind_throws {env : Env} {s : State w} {callee : Name} {names : List Name}
    (undef : readVar env callee s = .ok .undef s)
    (reads : ∀ x ∈ names, ∃ v, readVar env x s = .ok v s)
    (kind : DeclKind) (pattern : BindingPattern) (tail : List Stmt) (n : Nat) :
    run (n + 4 * names.length + 10) (.stmts env
      (.bind kind pattern (.call (.var callee) (names.map Expr.var)) :: tail), []) s =
      Error.raiseType "not a function" s := by
  rw [bind_run undef reads, show n + 4 * names.length + 10 - (4 * names.length + 6) = n + 4 by omega]
  rfl

/-- Before dispatch even a missing allocation row cannot be observed. -/
theorem bind_fuel {env : Env} {s : State w} {callee : Name} {names : List Name}
    (undef : readVar env callee s = .ok .undef s)
    (reads : ∀ x ∈ names, ∃ v, readVar env x s = .ok v s)
    (kind : DeclKind) (pattern : BindingPattern) (tail : List Stmt) (n : Nat)
    (low : n < 4 * names.length + 8) :
    run n (.stmts env (.bind kind pattern (.call (.var callee) (names.map Expr.var)) :: tail), []) s =
      .fuel := by
  rw [bind_run undef reads]
  have bound : n - (4 * names.length + 6) = 0 ∨ n - (4 * names.length + 6) = 1 := by omega
  rcases bound with h | h <;> rw [h] <;> rfl

def variableArguments? : (args : List Expr) →
    Option ((names : List Name) × PLift (names.map Expr.var = args))
  | [] => some ⟨[], ⟨rfl⟩⟩
  | .var x :: rest => do
    let ⟨names, ⟨same⟩⟩ ← variableArguments? rest
    return ⟨x :: names, ⟨by simp only [List.map_cons, same]⟩⟩
  | _ => none

/-- The checked guard describes the environment at the binding statement.
A caller carrying this across a host call must keep the callee undefined at
every reentrant invocation of the method. -/
structure Guard (body : List Stmt) where
  callee : Name
  arguments : List Name
  run : ∀ {w : World} (env : Env) (s : State w),
    readVar env callee s = .ok .undef s →
    (∀ x ∈ arguments, ∃ v, readVar env x s = .ok v s) → ∀ fuel,
    Machine.run fuel (.stmts env body, []) s =
      failure s (fuel - (4 * arguments.length + 6))

def check? : (body : List Stmt) → Option (Guard body)
  | .bind kind pattern (.call (.var callee) args) :: tail => do
    let ⟨names, ⟨same⟩⟩ ← variableArguments? args
    return ⟨callee, names, by
      subst args
      intro w env s undef reads fuel
      exact bind_run undef reads kind pattern tail fuel⟩
  | _ => none

/-- The first statement initializes a lexical local. Its write is visible in
the state returned by the throw. The callee and argument reads are checked
in that state, so aliasing the new local cannot invalidate these premises. -/
structure MethodGuard (body : List Stmt) where
  localName : Name
  callee : Name
  arguments : List Name
  run : ∀ {w : World} (env : Env) (s t : State w),
    initVar env localName .undef s = .ok () t →
    readVar env callee t = .ok .undef t →
    (∀ x ∈ arguments, ∃ v, readVar env x t = .ok v t) → ∀ fuel,
    Machine.run fuel (.stmts env body, []) s =
      failure t (fuel - (4 * arguments.length + 11))

/-- Recognize an empty local declaration followed by a checked binding call. -/
def methodGuard? : (body : List Stmt) → Option (MethodGuard body)
  | .decl .let_ localName .undef :: rest => do
    let g ← check? rest
    return ⟨localName, g.callee, g.arguments, by
      intro w env s t init undef reads fuel
      match fuel with
      | 0 | 1 | 2 | 3 => rw [Nat.sub_eq_zero_of_le (by omega)]; rfl
      | n + 4 =>
        change ((Next.over [.stmtsRest env rest] <$> guarded (do
          initVar env localName .undef
          give (.flow .normal))) >>= Machine.run n) s = _
        simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, init]
        cases n with
        | zero => rw [Nat.sub_eq_zero_of_le (by omega)]; rfl
        | succ n =>
          change Machine.run n (.stmts env rest, []) t = _
          rw [g.run env t undef reads n]
          congr 1
          omega⟩
  | _ => none

end CoreJS.UndefinedCall

end

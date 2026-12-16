module

public import Operations.OrderedExecution
public import EsmSplit.CoreJS.LinkWorld
public import EsmSplit.CoreJS.Machine

public section

namespace EsmSplit.Approaches.Operations.SharedPrefix

open CoreJS CoreJS.Machine

variable {w : World}

private theorem constant {s : State w} {a : Addr} {o : Obj} {name : DisplayName}
    {site : Option (Nat × Nat)} {self : Bool} {value : Float} {closed : Env}
    (found : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (.mk name .normal self [] [.ret (.num value)] site) closed []))
    (n : Nat) :
    Machine.call (n+6) (.obj a) .undef [] s = if n = 0 then .fuel else .ok (.num value) s := by
  simp only [Machine.call, dispatch, continuation?, getState, found, Option.bind_some, code,
    dispatchCall, dispatchCallWithDeferred, proxyCallTarget, inspectProxy, State.proxyOf, plain,
    M.bind_apply, pure, getNonProxyObj, Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
  cases n <;> rfl

/-- Once the initializer returns, the declaration frame performs the binding
operation and propagates its outcome, including a failed assignment. -/
theorem finish (env : Env) (kind : DeclKind) (x : Name) (v : Val) (n : Nat) :
    (Machine.run (n+3) (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow? : M w Flow) =
      ((if kind == .var then writeVar env x v else initVar env x v) >>= fun _ => pure .normal) := by
  let complete (m : M w Unit) :=
    (Next.over [] <$> guarded (do m; give (.flow .normal))) >>=
      Machine.run (n+2) >>= Ret.flow?
  have done (m : M w Unit) : complete m = (m >>= fun _ => pure .normal) := by
    funext s
    simp only [complete, map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases m s <;> rfl
  cases kind with
  | var => exact done (writeVar env x v)
  | let_ | «const» => exact done (initVar env x v)

private theorem value_ok {s : State w} {m : M w Val} {v : Val} (ok : m s = .ok v s)
    (k : List Frame) :
    (Next.over k <$> guarded (do give (.val (← m)))) s = .ok (.ret (.val v), k) s := by
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, ok]
  rfl

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) of a live,
ordinary nullary closure returning a numeric literal. Six ticks reach
dispatch. Entry and the six-tick body need seven more. At twelve ticks
the call exhausts fuel before the declaration frame can run. -/
private theorem constantBoundary {s : State w} {a src : Addr} {o : Obj} {env : Env} {f : Name}
    {name : DisplayName} {site : Option (Nat × Nat)} {self mutable : Bool} {value : Float} {closed : Env}
    (linked : env.vars.lookup f = some src)
    (cell : s.cellAt src = some ⟨some (.obj a), mutable⟩)
    (found : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (.mk name .normal self [] [.ret (.num value)] site) closed []))
    (kind : DeclKind) (x : Name) (n : Nat) :
    Machine.execStmt (n+12) env (.decl kind x (.call (.var f) [])) s =
      if n = 0 then .fuel else Machine.execStmt (n+12) env (.decl kind x (.num value)) s := by
  have read : readVar env f s = .ok (.obj a) s := by
    simp only [readVar, linked, M.bind_apply, getState, cell]
    rfl
  have called := constant found plain code n
  let stack := [Frame.declStmt env kind x]
  change ((Next.over (.callCallee env [] :: stack) <$> guarded (do give (.val (← readVar env f)))) >>=
    Machine.run (n+9) >>= Ret.flow?) s = _
  simp only [M.bind_apply, value_ok read]
  change ((Next.over stack <$> guarded (do give (.val (← Machine.call (n+6) (.obj a) .undef [])))) >>=
    Machine.run (n+6) >>= Ret.flow?) s = _
  cases n with
  | zero =>
    rw [ite_eq_left rfl] at called
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, called]
    rfl
  | succ n =>
    rw [ite_eq_right (Nat.succ_ne_zero n)] at called
    rw [ite_eq_right (Nat.succ_ne_zero n), OrderedMachine.literal (e := .num value) rfl,
      finish env kind x (.num value) (n+8)]
    simp only [M.bind_apply, value_ok called]
    have done := congrFun (finish (w := w) env kind x (.num value) (n+4)) s
    simp only [M.bind_apply] at done
    exact done

/-- The suspending machine itself performs just this initialization, even
with jobs pending. The proof inspects the live callee at the call site. -/
theorem constantInitializer {s : State w} {a src : Addr} {o : Obj} {env : Env} {f : Name}
    {name : DisplayName} {site : Option (Nat × Nat)} {self mutable : Bool} {value : Float} {closed : Env}
    (linked : env.vars.lookup f = some src)
    (cell : s.cellAt src = some ⟨some (.obj a), mutable⟩)
    (found : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (.mk name .normal self [] [.ret (.num value)] site) closed []))
    (x : Name) (n : Nat) :
    Machine.execStmt (n+16) env (.decl .const x (.call (.var f) [])) s =
      (initVar env x (.num value) >>= fun _ => pure .normal) s := by
  rw [constantBoundary linked cell found plain code .const x (n+4),
    ite_eq_right (Nat.succ_ne_zero _), OrderedMachine.literal (e := .num value) rfl,
    finish env .const x (.num value) (n+11)]
  rfl

/-- Reading a live alias leaves the state intact for the declaration frame. -/
theorem aliasInitializer {s : State w} {env : Env} {f : Name} {v : Val}
    (read : readVar env f s = .ok v s) (kind : DeclKind) (x : Name) (n : Nat) :
    Machine.execStmt (n+8) env (.decl kind x (.var f)) s =
      ((if kind == .var then writeVar env x v else initVar env x v) >>= fun _ => pure .normal) s := by
  let stack := [Frame.declStmt env kind x]
  change ((Next.over stack <$> guarded (do give (.val (← readVar env f)))) >>=
    Machine.run (n+6) >>= Ret.flow?) s = _
  simp only [M.bind_apply, value_ok read]
  have done := congrFun (finish (w := w) env kind x v (n+3)) s
  simp only [M.bind_apply] at done
  exact done

open CoreJS.LinkedBehavior

/-- For the supported lexical initializers, evaluating the binding identifier
and initializing the cell depend only on the linked heap and bindings.
The world and display are parameters, not observations. -/
@[expose] def Step (s : State World.probe) (n id : Nat) (env : Env) (stmt : Stmt)
    (next : State World.probe) : Prop :=
  ∀ w d, inRegion id (Machine.execStmt (n+8) env stmt) (linkState w d s) =
    .ok .normal (linkState w d next)

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) for a
resolved nullary constant function. Replay needs the callee object as
well as the binding: equal cells and equal heap sizes alone do not
preserve executable code. The job queue and other regions may change. -/
structure Constant (s : State w) (env : Env) (f : Name) where
  src : Addr
  addr : Addr
  value : Float
  present : ∃ o, s.objAt addr = some o
  boundary : ∀ {world : World} (t : State world), t.cellAt src = s.cellAt src →
    t.objAt addr = s.objAt addr → ∀ kind x n,
    Machine.execStmt (n+12) env (.decl kind x (.call (.var f) [])) t =
      if n = 0 then .fuel else Machine.execStmt (n+12) env (.decl kind x (.num value)) t

/-- Resolve the callee in the reached store, including aliases and
rebinding. A proxy, parameters, bound arguments or any other body leave
[Call](https://tc39.es/ecma262/#sec-call) unproved. -/
def constant? (s : State w) (env : Env) (f : Name) : Option (Constant s env f) := do
  let some src := (env.vars.lookup f).attach | none
  match cell : s.cellAt src.val with
  | some ⟨some (.obj a), _⟩ =>
    let some o := (s.objAt a).attach | none
    match plain : o.val.proxy, code : o.val.code with
    | none, some (.closure (.mk _ .normal _ [] [.ret (.num value)] _) _ []) =>
      return ⟨src.val, a, value, ⟨_, o.property⟩, fun t binding object =>
        constantBoundary (s := t) src.property (binding.trans cell) (object.trans o.property) plain code⟩
    | _, _ => none
  | _ => none

/-- Construct a single post-state that describes the machine run for
every instantiation of a link snapshot. Check each read in the state left
by its predecessors, including writes to a callee's binding. -/
def checkWith? (step : (s : State World.probe) → (n : Nat) → (u : LinkedUnit) →
    Option {next // Step s n u.id u.env u.stmt next}) (s : State World.probe) (n : Nat) (us : List LinkedUnit) :
    Option {next : State World.probe // ∀ w d,
      Machine.runUnits (n+8) us (linkState w d s) = .ok () (linkState w d next)} :=
  match us with
  | [] => some ⟨s, fun _ _ => rfl⟩
  | (id, stmt, env) :: tail => do
    let ⟨mid, first⟩ ← step s n (id, stmt, env)
    let ⟨last, rest⟩ ← checkWith? step mid n tail
    return ⟨last, by
      intro w d
      simp only [Machine.runUnits, M.bind_apply, first w d]
      exact rest w d⟩

end EsmSplit.Approaches.Operations.SharedPrefix

end

module

public import Operations.MachineReduction
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.FreshCell
public import EsmSplit.CoreJS.RegExpFactoryRuntime

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineConstruction

open CoreJS CoreJS.Machine

variable {w : World} {text : JSString} {data : RegExpData}

/-- The existing realm contract for the constructor binding. A same-named
lexical binding does not lower to a global reference. -/
abbrev Native (w : World) :=
  (readObservedRef (.binding "RegExp") : M w Val) = pure (.host IntrinsicName.regExp)

/-- [EvaluateNew](https://tc39.es/ecma262/#sec-evaluatenew): the observed
binding is resolved before evaluating the argument. -/
private theorem callee (read : Native w) (env : Env) (e : Expr) (k : List Frame) (n : Nat) :
    (Machine.run (n+5) (.expr env (.new (.prim (.globalRef "RegExp") []) [e]), k) : M w Ret) =
      Machine.run n (.args env [e], .newArgs (.host IntrinsicName.regExp) :: k) := by
  let stack := Frame.newCallee env [e] :: k
  change ((Next.over stack <$> guarded (do give (.val (← readObservedRef (.binding "RegExp"))))) >>=
    Machine.run (n+1)) = _
  rw [read]
  rfl

private theorem construct (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (k : List Frame) (n : Nat) :
    (Machine.run (n+6) (.expr env (.str text),
        .argHead env false [] :: .newArgs (.host IntrinsicName.regExp) :: k) : M w Ret) =
      (alloc (regexpObject data) >>= fun a => Machine.run (n+1) (.ret (.val (.obj a)), k)) := by
  change ((Next.over k <$> guarded (do give (.val (← constructRegExp [.str text])))) >>=
    Machine.run (n+1)) = _
  unfold constructRegExp
  rw [valid]
  funext s
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  unfold alloc
  cases s.heap[s.region]? <;> rfl

/-- [EvaluateNew](https://tc39.es/ecma262/#sec-evaluatenew) with a single
primitive string and implicit flags. Five ticks resolve the constructor,
six evaluate the argument list and perform Construct. The nested constructor
needs one remaining tick, which the caller can reuse. -/
theorem evaluateNew (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (k : List Frame) (n : Nat) :
    (Machine.run (n+12) (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k) : M w Ret) =
      (alloc (regexpObject data) >>= fun a => Machine.run (n+1) (.ret (.val (.obj a)), k)) := by
  rw [callee read env _ k (n+7)]
  exact construct valid env k n

/-- Without a tick for Construct the machine cannot even attempt allocation. -/
theorem exhausted (read : Native w) (text : JSString) (env : Env) (k : List Frame) :
    (Machine.run 11 (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k) : M w Ret) =
      outOfFuel := by
  rw [callee read env _ k 6]
  rfl

/-- The final tick belongs to Construct and the caller simultaneously.
At zero remaining ticks the constructor itself exhausts fuel. -/
theorem expression {s t : State w} {a : Addr} (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (made : alloc (regexpObject data) s = .ok a t) (env : Env) (k : List Frame) (n : Nat) :
    Machine.run (n+11) (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k) s =
      Machine.run n (.ret (.val (.obj a)), k) t := by
  cases n with
  | zero => exact congrFun (exhausted read text env k) s
  | succ n =>
    rw [evaluateNew read valid env k n, M.bind_apply, made]

private theorem factoryBody (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (p : Name) (s : State w) (arg : readVar env p s = .ok (.str text) s) (n : Nat) :
    (Machine.run (n+15) (.stmts env [.ret (RegExpFactory.body p)], []) >>= Ret.flow? >>=
      Flow.functionResult) s =
      (alloc (regexpObject data) >>= fun a => if n = 0 then outOfFuel else pure (.obj a)) s := by
  let k := [Frame.retStmt, Frame.stmtsRest env []]
  change (Machine.run (n+13) (.expr env (RegExpFactory.body p), k)
    >>= Ret.flow? >>= Flow.functionResult) s = _
  have same : Machine.run (n+13) (.expr env (RegExpFactory.body p), k) s =
      Machine.run (n+13) (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k) s := by
    rw [RegExpFactory.body, callee read env _ k (n+8), callee read env _ k (n+8)]
    let stack := Frame.argHead env false [] :: .newArgs (.host IntrinsicName.regExp) :: k
    change ((Next.over stack <$> guarded (do give (.val (← readVar env p)))) >>=
      Machine.run (n+6)) s = _
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, arg]
    rfl
  simp only [M.bind_apply, same, evaluateNew read valid env k (n+1)]
  cases alloc (W := w) (regexpObject data) s <;> cases n <;> rfl

open RegExpFactory (allocate)

private theorem invoke {s : State w} {a : Addr} {o : Obj} {label : DisplayName}
    {self : Bool} {p : Name} {site : Option (Nat × Nat)} {closed : Env}
    (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (noArgs : "arguments" ∉ freeStmts [.ret (RegExpFactory.body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (RegExpFactory.body p)])
    (obj : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (RegExpFactory.factory label self p site) closed [])) (n : Nat) :
    Machine.call (n+16) (.obj a) .undef [.str text] s =
      (allocate text data >>= fun v => if n = 0 then outOfFuel else pure v) s := by
  simp only [Machine.call, dispatch, continuation?, getState, obj, Option.bind_some, code,
    dispatchCall, dispatchCallWithDeferred, proxyCallTarget, inspectProxy, State.proxyOf, plain,
    M.bind_apply, pure, getNonProxyObj, Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
  change (enterFunction (RegExpFactory.factory label self p site) closed .undef [.str text] >>= fun env =>
    Machine.run (n+15) (.stmts env [.ret (RegExpFactory.body p)], []) >>= Ret.flow? >>=
      Flow.functionResult) s = _
  rw [RegExpFactory.enter _ _ _ _ _ _ noArgs noTarget]
  simp only [allocate, M.bind_apply]
  cases made : newCell ⟨some (.str text), true⟩ s with
  | ok cell t =>
    let env := { closed with this := Val.undef, vars := (p, cell) :: closed.vars }
    have arg : readVar env p t = .ok (.str text) t := by
      simp [env, readVar, getState, M.bind_apply, newCell_value made]
      rfl
    refine (factoryBody read valid env p t arg n).trans ?_
    simp only [M.bind_apply]
    cases alloc (regexpObject data) t <;> rfl
  | _ => rfl


def store (env : Env) (x : Name) (make : M w Val) : M w Flow := do
  writeVar env x (← make)
  pure .normal

theorem direct (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (x : Name) (n : Nat) :
    (Machine.execStmt (n+27) env
      (.decl .var x (.new (.prim (.globalRef "RegExp") []) [.str text])) : M w Flow) =
        store env x (alloc (regexpObject data) >>= fun a => pure (.obj a)) := by
  let k := [Frame.declStmt env .var x]
  change (Machine.run (n+26) (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k)
    >>= Ret.flow?) = _
  rw [evaluateNew read valid env k (n+14), bind_assoc]
  simp only [k, SharedPrefix.finish env .var x _ (n+12), store, bind_assoc, pure_bind]
  rfl

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) reaches the
factory after ten declaration ticks. The nested call needs seventeen more,
including the parameter cell and return through the statement list. -/
theorem callDecl {s : State w} {a : Addr} {o : Obj} {label : DisplayName}
    {self : Bool} {p : Name} {site : Option (Nat × Nat)} {closed : Env}
    (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (noArgs : "arguments" ∉ freeStmts [.ret (RegExpFactory.body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (RegExpFactory.body p)])
    (obj : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (RegExpFactory.factory label self p site) closed []))
    {env : Env} {f : Name} (live : readVar env f s = .ok (.obj a) s)
    (kind : DeclKind) (x : Name) (n : Nat) :
    Machine.execStmt (n+26) env (.decl kind x (.call (.var f) [.str text])) s =
      (allocate text data >>= fun v => if n = 0 then outOfFuel else
        (if kind == .var then writeVar env x v else initVar env x v) >>= fun _ => pure .normal) s := by
  let k := [Frame.declStmt env kind x]
  change ((Next.over (.callCallee env [.str text] :: k) <$> guarded (do give (.val (← readVar env f)))) >>=
    Machine.run (n+23) >>= Ret.flow?) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, live]
  change ((Next.over k <$> guarded (do give (.val (← Machine.call (n+16) (.obj a) .undef [.str text])))) >>=
    Machine.run (n+16) >>= Ret.flow?) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply,
    invoke read valid noArgs noTarget obj plain code]
  cases allocate (w := w) text data s with
  | ok v u =>
    cases n with
    | zero => rfl
    | succ n =>
      have done := congrFun (SharedPrefix.finish (w := w) env kind x v (n+14)) u
      simp only [M.bind_apply] at done
      exact done
  | _ => rfl

/-- Resolve the actual callee once. Replay requires the same binding and
function object, whether across a local peer or a change of world. -/
structure Factory (s : State w) (env : Env) (f : Name) where
  src : Addr
  addr : Addr
  run : ∀ {v : World} {t : State v}, t.cellAt src = s.cellAt src → t.objAt addr = s.objAt addr →
    ∀ {text data}, Native v → regexpConstructorData [.str text] = .ok data → ∀ kind x n,
      Machine.execStmt (n+26) env (.decl kind x (.call (.var f) [.str text])) t =
        (allocate text data >>= fun value => if n = 0 then outOfFuel else
          (if kind == .var then writeVar env x value else initVar env x value) >>= fun _ => pure .normal) t

def factory? (s : State w) (env : Env) (f : Name) : Option (Factory s env f) := do
  let some src := (env.vars.lookup f).attach | none
  match cell : s.cellAt src.val with
  | some ⟨some (.obj a), _⟩ =>
    let some o := (s.objAt a).attach | none
    match plain : o.val.proxy, code : o.val.code with
    | none, some (.closure (.mk _ .normal _ [p] [.ret
        (.new (.prim (.globalRef "RegExp") []) [.var y])] _) _ []) =>
      if safe : y = p ∧ "arguments" ∉ freeStmts [.ret (RegExpFactory.body p)] ∧
          newTargetName ∉ freeStmts [.ret (RegExpFactory.body p)] then
        return ⟨src.val, a, by
          obtain ⟨rfl, noArgs, noTarget⟩ := safe
          intro v t binding object text data read valid
          have live : readVar env f t = .ok (.obj a) t := by
            simp only [readVar, src.property, getState, M.bind_apply, binding, cell]
            rfl
          exact callDecl read valid noArgs noTarget (object.trans o.property) plain code live⟩
      else none
    | _, _ => none
  | _ => none

theorem localStore {r : Nat} {R : Addr → Prop} {env : Env} {x : Name} {make : M w Val}
    (own : LinkedBehavior.inRegion r env x) (h : Local r R make) : Local r R (store env x make) :=
  h.bind' fun v => (local_writeVar (fun _ h => LinkedBehavior.inRegion_owns own h) v).bind' fun _ =>
    local_pure _

/-- [RegExp ( pattern, flags )](https://tc39.es/ecma262/#sec-regexp-pattern-flags)
with one validated string and implicit flags, either directly or via a
one-parameter ordinary closure returning just this construction. The
factory allocates a parameter cell even though it never escapes. -/
def reduce? (read : Native w) (s : State w) (peer : Nat) :
    (n : Nat) → (a : LinkedUnit) → Option (MachineReduction.Reduction peer s n a)
  | n+19, (i, .decl .var x e, env) => do
    if own : LinkedBehavior.inRegion (i+1) env x then
      match shape : e with
      | .new (.prim (.globalRef "RegExp") []) [.str text] =>
        match valid : regexpConstructorData [.str text] with
        | .error _ => none
        | .ok data =>
          return ⟨store env x (alloc (regexpObject data) >>= fun a => pure (.obj a)),
            localStore own ((local_alloc _).bind' fun _ => local_pure _),
            by subst e; exact fun t _ => congrFun (direct read valid env x n) t⟩
      | .call (.var f) [.str text] =>
        let factory ← factory? s env f
        match valid : regexpConstructorData [.str text] with
        | .error _ => none
        | .ok data =>
          if safe : factory.src.region ≠ peer+1 ∧ factory.addr.region ≠ peer+1 then
            return ⟨store env x (allocate text data),
              localStore own ((local_newCell _).bind' fun _ =>
                (local_alloc _).bind' fun _ => local_pure _), by
              subst e
              intro t stable
              simpa only [store, Nat.succ_ne_zero, ↓reduceIte, beq_self_eq_true] using
                factory.run (stable.cells _ safe.1) (stable.heap _ safe.2) read valid .var x (n+1)⟩
          else none
      | _ => none
    else none
  | _, _ => none


end EsmSplit.Approaches.Operations.MachineConstruction

end

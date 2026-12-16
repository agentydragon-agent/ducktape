module

public import Operations.SharedPrefix
public import EsmSplit.CoreJS.RegExpFactory

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineConstruction

open CoreJS CoreJS.Machine

variable {w : World} {text : JSString} {data : RegExpData}

/-- The existing realm contract for the constructor binding. A same-named
lexical binding does not lower to a global reference. -/
abbrev Native (w : World) := w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp)

/-- [EvaluateNew](https://tc39.es/ecma262/#sec-evaluatenew): the observed
binding is resolved before evaluating the argument. -/
private theorem callee (read : Native w) (env : Env) (e : Expr) (k : List Frame) (n : Nat) :
    (Machine.run true (n+5) (.expr env (.new (.prim (.globalRef "RegExp") []) [e]), k) : M w Ret) =
      Machine.run true n (.args env [e], .newArgs (.host IntrinsicName.regExp) :: k) := by
  let stack := Frame.newCallee env [e] :: k
  change ((Next.over stack <$> guarded (do give (.val (← readObservedRef (.binding "RegExp"))))) >>=
    Machine.run true (n+1)) = _
  rw [read.readObservedRef_eq_pure (by decide)]
  rfl

private theorem construct (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (k : List Frame) (n : Nat) :
    (Machine.run true (n+6) (.expr env (.str text),
        .argHead env false [] :: .newArgs (.host IntrinsicName.regExp) :: k) : M w Ret) =
      (alloc (regexpObject data) >>= fun a => Machine.run true (n+1) (.ret (.val (.obj a)), k)) := by
  change ((Next.over k <$> guarded (do give (.val (← constructRegExp [.str text])))) >>=
    Machine.run true (n+1)) = _
  unfold constructRegExp
  rw [valid]
  funext s
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  unfold alloc
  cases s.heap[s.region]? <;> rfl


private theorem factoryBody (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (p : Name) (s : State w) (arg : readVar env p s = .ok (.str text) s) (n : Nat) :
    (Machine.run true (n+16) (.stmts env [.ret (RegExpFactory.body p)], []) >>= Ret.flow? >>=
      Flow.functionResult) s =
      (alloc (regexpObject data) >>= fun a => pure (.obj a)) s := by
  let k := [Frame.retStmt, Frame.stmtsRest env []]
  change (Machine.run true (n+14) (.expr env (.new (.prim (.globalRef "RegExp") []) [.var p]), k)
    >>= Ret.flow? >>= Flow.functionResult) s = _
  rw [callee read env _ k (n+9)]
  have same : Machine.run true (n+9) (.args env [.var p],
       .newArgs (.host IntrinsicName.regExp) :: k) s =
      Machine.run true (n+8) (.expr env (.str text),
        .argHead env false [] :: .newArgs (.host IntrinsicName.regExp) :: k) s := by
    let stack := Frame.argHead env false [] :: .newArgs (.host IntrinsicName.regExp) :: k
    change ((Next.over stack <$> guarded (do give (.val (← readVar env p)))) >>=
      Machine.run true (n+7)) s = _
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, arg]
    rfl
  simp only [M.bind_apply, same, construct valid env k (n+2)]
  cases alloc (W := w) (regexpObject data) s <;> rfl


open RegExpFactory (allocate)

private theorem invoke {s : State w} {a : Addr} {o : Obj} {label : DisplayName}
    {self : Bool} {p : Name} {site : Option (Nat × Nat)} {closed : Env}
    (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (noArgs : "arguments" ∉ freeStmts [.ret (RegExpFactory.body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (RegExpFactory.body p)])
    (obj : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (RegExpFactory.factory label self p site) closed [])) (n : Nat) :
    Machine.call true (n+17) (.obj a) .undef [.str text] s = allocate text data s := by
  simp only [Machine.call, dispatch, continuation?, getState, obj, Option.bind_some, code,
    dispatchCall, dispatchCallWithDeferred, proxyCallTarget, inspectProxy, State.proxyOf, plain,
    M.bind_apply, pure, getNonProxyObj, Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
  change (enterFunction (RegExpFactory.factory label self p site) closed .undef [.str text] >>= fun env =>
    Machine.run true (n+16) (.stmts env [.ret (RegExpFactory.body p)], []) >>= Ret.flow? >>=
      Flow.functionResult) s = _
  rw [RegExpFactory.enter _ _ _ _ _ _ noArgs noTarget]
  simp only [allocate, M.bind_apply]
  cases made : newCell ⟨some (.str text), true⟩ s with
  | ok cell t =>
    let env := { closed with this := Val.undef, vars := (p, cell) :: closed.vars }
    have arg : readVar env p t = .ok (.str text) t := by
      simp [env, readVar, getState, M.bind_apply, newCell_value made]
      rfl
    exact factoryBody read valid env p t arg n
  | _ => rfl


def store (env : Env) (x : Name) (make : M w Val) : M w Flow := do
  writeVar env x (← make)
  pure .normal

theorem direct (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (env : Env) (x : Name) (n : Nat) :
    (Machine.execStmt true (n+27) env
      (.decl .var x (.new (.prim (.globalRef "RegExp") []) [.str text])) : M w Flow) =
        store env x (alloc (regexpObject data) >>= fun a => pure (.obj a)) := by
  let k := [Frame.declStmt env .var x]
  change (Machine.run true (n+26) (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k)
    >>= Ret.flow?) = _
  rw [callee read env _ k (n+21)]
  change (Machine.run true (n+20) (.expr env (.str text),
    .argHead env false [] :: .newArgs (.host IntrinsicName.regExp) :: k) >>= Ret.flow?) = _
  rw [construct valid env k (n+14), bind_assoc]
  simp only [k, SharedPrefix.finish env .var x _ (n+12), store, bind_assoc, pure_bind]
  rfl

theorem callDecl {s : State w} {a : Addr} {o : Obj} {label : DisplayName}
    {self : Bool} {p : Name} {site : Option (Nat × Nat)} {closed : Env}
    (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (noArgs : "arguments" ∉ freeStmts [.ret (RegExpFactory.body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (RegExpFactory.body p)])
    (obj : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (RegExpFactory.factory label self p site) closed []))
    {env : Env} {f : Name} (live : readVar env f s = .ok (.obj a) s) (x : Name) (n : Nat) :
    Machine.execStmt true (n+27) env (.decl .var x (.call (.var f) [.str text])) s =
      store env x (allocate text data) s := by
  let k := [Frame.declStmt env .var x]
  change ((Next.over (.callCallee env [.str text] :: k) <$> guarded (do give (.val (← readVar env f)))) >>=
    Machine.run true (n+24) >>= Ret.flow?) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, live]
  change ((Next.over k <$> guarded (do give (.val (← Machine.call true (n+17) (.obj a) .undef [.str text])))) >>=
    Machine.run true (n+17) >>= Ret.flow?) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply,
    invoke read valid noArgs noTarget obj plain code, store, allocate]
  cases newCell ⟨some (.str text), true⟩ s with
  | ok cell t =>
    simp only
    cases alloc (regexpObject data) t with
    | ok addr u =>
      have done := congrFun (SharedPrefix.finish (w := w) env .var x (.obj addr) (n+14)) u
      simp only [M.bind_apply] at done
      exact done
    | _ => rfl
  | _ => rfl


/-- Replace a statement by a region-local action at this state and any
state reached by replacing just the peer's rows. -/
structure Reduction (s : State w) (peer n : Nat) (a : LinkedUnit) where
  action : M w Flow
  confined : Local (a.id+1) (fun c => c.region ≠ peer+1) action
  same : ∀ t : State w, (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
    (∀ o : Addr, o.region ≠ peer+1 → t.objAt o = s.objAt o) →
    Machine.execStmt true (n+8) a.env a.stmt t = action t

theorem localStore {r : Nat} {R : Addr → Prop} {env : Env} {x : Name} {make : M w Val}
    (own : LinkedBehavior.inRegion r env x) (h : Local r R make) : Local r R (store env x make) :=
  h.bind' fun v => (local_writeVar (fun _ h => LinkedBehavior.inRegion_owns own h) v).bind' fun _ =>
    local_pure _

/-- [RegExp ( pattern, flags )](https://tc39.es/ecma262/#sec-regexp-pattern-flags)
with one validated string and implicit flags, either directly or via a
one-parameter ordinary closure returning just this construction. The
factory allocates a parameter cell even though it never escapes. -/
def reduce? (read : Native w) (s : State w) (peer : Nat) :
    (n : Nat) → (a : LinkedUnit) → Option (Reduction s peer n a)
  | n+19, (i, .decl .var x e, env) => do
    if own : LinkedBehavior.inRegion (i+1) env x then
      match shape : e with
      | .new (.prim (.globalRef "RegExp") []) [.str text] =>
        match valid : regexpConstructorData [.str text] with
        | .error _ => none
        | .ok data =>
          return ⟨store env x (alloc (regexpObject data) >>= fun a => pure (.obj a)),
            localStore own ((local_alloc _).bind' fun _ => local_pure _),
            by subst e; exact fun t _ _ => congrFun (direct read valid env x n) t⟩
      | .call (.var f) [.str text] =>
        match valid : regexpConstructorData [.str text], linked : env.vars.lookup f with
        | .ok data, some src =>
          match cell : s.cellAt src with
          | some ⟨some (.obj a), mutability⟩ =>
            match found : s.objAt a with
            | some o =>
              match plain : o.proxy, code : o.code with
              | none, some (.closure (.mk label .normal self [p] [.ret
                  (.new (.prim (.globalRef "RegExp") []) [.var y])] site) closed []) =>
                if safe : src.region ≠ peer+1 ∧ a.region ≠ peer+1 ∧ y = p ∧
                    "arguments" ∉ freeStmts [.ret (RegExpFactory.body p)] ∧
                    newTargetName ∉ freeStmts [.ret (RegExpFactory.body p)] then
                  return ⟨store env x (allocate text data),
                    localStore own ((local_newCell _).bind' fun _ =>
                      (local_alloc _).bind' fun _ => local_pure _), by
                    subst e
                    obtain ⟨hs, ha, rfl, noArgs, noTarget⟩ := safe
                    intro t cells objs
                    have live : readVar env f t = .ok (.obj a) t := by
                      simp only [readVar, linked, getState, M.bind_apply, cells src hs, cell]
                      rfl
                    exact callDecl read valid noArgs noTarget ((objs a ha).trans found) plain code live x n⟩
                else none
              | _, _ => none
            | _ => none
          | _ => none
        | _, _ => none
      | _ => none
    else none
  | _, _ => none


/-- A local peer changes only its own rows. Both evaluations of the
reduced statement therefore see the same external bindings and objects. -/
theorem Reduction.commute {s : State w} {n : Nat} {a b : LinkedUnit}
    (left : Reduction s b.id n a)
    (right : Local (b.id+1) (fun c => c.region ≠ a.id+1)
      (Machine.execStmt true (n+8) b.env b.stmt : M w Flow))
    (diff : a.id ≠ b.id) {x y : Flow} {t u : State w}
    (first : CoreJS.inRegion a.id (Machine.execStmt true (n+8) a.env a.stmt) s = .ok x t)
    (second : CoreJS.inRegion b.id (Machine.execStmt true (n+8) b.env b.stmt) t = .ok y u) :
    ∃ v, CoreJS.inRegion b.id (Machine.execStmt true (n+8) b.env b.stmt) s = .ok y v ∧
      CoreJS.inRegion a.id (Machine.execStmt true (n+8) a.env a.stmt) v = .ok x u := by
  obtain ⟨t', hit, rfl⟩ := inRegion_ok_state first
  rw [left.same {s with region := a.id+1} (fun _ _ => rfl) (fun _ _ => rfl)] at hit
  obtain ⟨v, peer, moved⟩ := local_inRegion_commute diff left.confined right
    (fun _ h => h) (fun _ h => h) s _ u x y (inRegion_of hit) second
  refine ⟨v, peer, ?_⟩
  obtain ⟨v', hp, rfl⟩ := inRegion_ok_state peer
  obtain ⟨H, C, eq, _⟩ := right {s with region := b.id+1} {s with region := b.id+1}
    _ _ ⟨rfl, rfl, rfl, rfl, fun _ _ => rfl⟩ hp
  subst v'
  obtain ⟨u', final, rfl⟩ := inRegion_ok_state moved
  apply inRegion_of (u := u')
  rw [left.same]
  · exact final
  · intro c hc
    change ({s with region := b.id+1}.put (b.id+1) H C).cellAt c = _
    rw [State.cellAt_put, ite_eq_right hc]
    rfl
  · intro o ho
    change ({s with region := b.id+1}.put (b.id+1) H C).objAt o = _
    rw [State.objAt_put, ite_eq_right ho]
    rfl

end EsmSplit.Approaches.Operations.MachineConstruction

end

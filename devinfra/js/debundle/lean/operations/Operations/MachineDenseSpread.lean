module

public import Operations.SharedPrefix
public import EsmSplit.CoreJS.DenseArraySpread
public import EsmSplit.CoreJS.LinkedPivotCheck

public section

/-! Reached-state ArrayAccumulation for primitive literals, own data paths
and spreads of dense string arrays held in lexical cells. This does not infer a host
promise: it checks the actual iterator and index descriptors after the
prefix. An unsupported operand, a possible interference or insufficient
iterator fuel leaves the exchange unproved. -/

namespace EsmSplit.Approaches.Operations.MachineDenseSpread

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

variable {w : World} {s t : State w} {peer : Nat}

/-- A local peer can replace its region. This also permits entering the
spread's allocation region, which changes neither store. -/
structure Stable (peer : Nat) (s t : State w) : Prop where
  cells : ∀ a : Addr, a.region ≠ peer+1 → t.cellAt a = s.cellAt a
  heap : ∀ a : Addr, a.region ≠ peer+1 → t.objAt a = s.objAt a

theorem Stable.native (h : Stable peer s t) (native : NativeArrayIteration s) :
    NativeArrayIteration t := by
  apply native.ofProps
  · rw [h.heap arrayProto (by exact Nat.zero_ne_add_one _)]
  · rw [h.heap arrayIteratorProto (by exact Nat.zero_ne_add_one _)]

/-- ArrayAccumulation (#sec-runtime-semantics-arrayaccumulation) for a
spread of a live lexical array. GetIterator (#sec-getiterator) and the
native iterator steps consume the machine's remaining iterator budget,
even when the operand produces no elements. -/
private theorem spreadHead (env : Env) (addr : Addr) (vs : List Val)
    (tail : List Expr) (k : List Frame) (n : Nat)
    (values : iteratorValues n (Machine.call true n) (.obj addr) s = .ok vs s) :
    Machine.run true (n+1) (.ret (.val (.obj addr)), .argHead env true tail :: k) s =
      Machine.run true n (.args env tail, .argTail vs :: k) s := by
  change (Next.over k <$> guarded (do
    let front ← iteratorValues n (Machine.call true n) (.obj addr)
    pure (.args env tail, [.argTail front])) >>= Machine.run true n) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, values]
  rfl

/-- Each static member adds four transitions: enter the base, resume
GetValue, evaluate the string key and perform the property read. -/
private def extra : Expr → Nat
  | .get base _ => extra base + 4
  | _ => 0

private def cost : List Expr → Nat
  | [] => 0
  | e :: es => cost es + extra e + 4

private structure Path (peer : Nat) (s : State w) (env : Env) (e : Expr) where
  value : Val
  run : ∀ t, Stable peer s t → ∀ n k,
    Machine.run true (n + extra e + 1) (.expr env e, k) t =
      Machine.run true n (.ret (.val value), k) t

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) for a live binding
and [OrdinaryGet](https://tc39.es/ecma262/#sec-ordinaryget) for successive
own data descriptors. Check the receiver at every hop, including aliases.
No inference about host lookups, accessors, proxies or prototype chains. -/
private def path? (peer : Nat) (s : State w) (env : Env) :
    (e : Expr) → Option (Path peer s env e)
  | .var name => do
    match found : env.vars.lookup name with
    | none => none
    | some src =>
      match live : s.cellAt src with
      | some ⟨some value, _⟩ =>
        if safe : src.region ≠ peer+1 then
          return ⟨value, by
            intro t stable n k
            change (Next.over k <$> guarded (do give (.val (← readVar env name))) >>=
              Machine.run true n) t = _
            simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, readVar, found, getState,
              stable.cells src safe, live]
            rfl⟩
        else none
      | _ => none
  | .get base (.str (.text key)) => do
    let parent ← path? peer s env base
    match recv : parent.value with
    | .obj addr =>
      if safe : addr.region ≠ peer+1 then
        match atObj : s.objAt addr with
        | none => none
        | some o =>
          if plain : o.proxy = none then
            match data : o.props.lookup (.str key) with
            | some (.data value _ _ _) =>
              return ⟨value, by
                intro t stable n k
                have get := getProp_ownData (Machine.call true n) ((stable.heap addr safe).trans atObj) plain data
                rw [show n + extra (.get base (.str (.text key))) + 1 = n+3 + extra base + 1 + 1 by
                  simp only [extra]; omega]
                change Machine.run true (n+3 + extra base + 1)
                  (.expr env base, .getBase env (.str key) :: k) t = _
                rw [parent.run t stable, recv]
                change (Next.over k <$> guarded (do give (.val (← getProp (Machine.call true n)
                  (.obj addr) (.str key)))) >>= Machine.run true n) t = _
                simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, get]
                rfl⟩
            | _ => none
          else none
      else none
    | _ => none
  | _ => none

private structure Head (peer : Nat) (s : State w) (env : Env) (e : Expr) (n : Nat) where
  values : List Val
  run : ∀ t, Stable peer s t → ∀ tail k,
    Machine.run true (n + extra e + 3) (.args env (e :: tail), k) t =
      Machine.run true n (.args env tail, .argTail values :: k) t

private def head? (peer : Nat) (s : State w) (env : Env) (n : Nat) :
    (e : Expr) → Option (Head peer s env e n)
  | .spreadArg (.var name) => do
    let path ← path? peer s env (.var name)
    match recv : path.value with
    | .obj addr =>
      if safe : addr.region ≠ peer+1 then
        match atObj : s.objAt addr with
        | none => none
        | some o =>
          let ⟨native⟩ ← nativeArrayIteration? s
          let snapshot ← denseStringSnapshot? o
          if enough : snapshot.texts.length < n then
            return ⟨snapshot.texts.map Val.str, by
              intro t stable tail k
              change Machine.run true (n+1 + extra (.var name) + 1)
                (.expr env (.var name), .argHead env true tail :: k) t = _
              rw [path.run t stable, recv]
              apply spreadHead
              rw [snapshot.iterate ((stable.heap addr safe).trans atObj) (stable.native native),
                  ite_eq_left enough]⟩
          else none
      else none
    | _ => none
  | .get base key => do
    let path ← path? peer s env (.get base key)
    return ⟨[path.value], by
      intro t stable tail k
      rw [show n + extra (.get base key) + 3 = n+1 + extra (.get base key) + 1 + 1 by omega]
      change Machine.run true (n+1 + extra (.get base key) + 1)
        (.expr env (.get base key), .argHead env false tail :: k) t = _
      rw [path.run t stable]
      rfl⟩
  | e =>
    match lit : e.literalValue? with
    | none => none
    | some v => some ⟨[v], by
        intro t _ tail k
        have zero : extra e = 0 := by cases e <;> simp_all [extra, Expr.literalValue?]
        rw [zero, Nat.add_zero]
        exact congrFun (OrderedMachine.literalHead lit env tail k n) t⟩

private structure Elements (peer : Nat) (s : State w) (env : Env) (es : List Expr) (n : Nat) where
  values : List Val
  run : ∀ t, Stable peer s t → ∀ k,
    Machine.run true (n + cost es + 1) (.args env es, k) t =
      Machine.run true n (.ret (.vals values), k) t

/-- Count expressions, not yielded values: one argTail is saved per
operand. Each spread must finish at the fuel at its own argHead. -/
private def elements? (peer : Nat) (s : State w) (env : Env) :
    (es : List Expr) → (n : Nat) → Option (Elements peer s env es n)
  | [], _ => some ⟨[], by intro t _ k; simp only [cost, Nat.add_zero]; rfl⟩
  | e :: es, n => do
    let head ← head? peer s env (n+1 + cost es + 1) e
    let tail ← elements? peer s env es (n+1)
    return ⟨head.values ++ tail.values, by
      intro t stable k
      rw [show n + cost (e :: es) + 1 = n+1 + cost es + 1 + extra e + 3 by
        simp only [cost]; omega, head.run t stable, tail.run t stable]
      match tail.values with
      | [] | [_] | _ :: _ :: _ => rfl⟩

/-- At the current prefix a spread is the same allocation on either side
of the peer. The replacement itself no longer reads the iterator. -/
structure Reduction (peer : Nat) (s : State w) (n : Nat) (u : LinkedUnit) where
  action : M w Flow
  frame : Local (u.id+1) (fun c => c.region ≠ peer+1) action
  same : ∀ t, Stable peer s t → Machine.execStmt true (n+8) u.env u.stmt t = action t

private theorem discard (vs : List Val) (n : Nat) :
    (Machine.run true (n+4) (.ret (.vals vs), [.arrayDone, .exprStmt]) >>= Ret.flow? : M w Flow) =
      (alloc (arrayObject vs) >>= fun _ => pure .normal) := by
  have step : (Machine.run true (n+4) (.ret (.vals vs), [.arrayDone, .exprStmt]) : M w Ret) =
      (Next.over [.exprStmt] <$> guarded (do give (.val (.obj (← alloc (arrayObject vs))))) >>=
        Machine.run true (n+3)) := by
    match vs with
    | [] | [_] | _ :: _ :: _ => rfl
  rw [step]
  funext t
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, alloc]
  cases t.heap[t.region]? <;> rfl

def reduce? (peer : Nat) (s : State w) (n : Nat) :
    (u : LinkedUnit) → Option (Reduction peer s n u)
  | (id, .decl .const x (.get base key), env) => do
    let e := Expr.get base key
    if ready : LinkedBehavior.inRegion (id+1) env x ∧ extra e ≤ n+3 then
      let path ← path? peer s env e
      let m := n+3 - extra e
      return ⟨(initVar env x path.value >>= fun _ => pure .normal),
        (local_initVar (fun _ h => inRegion_owns ready.1 h) _).bind' fun _ => local_pure _, by
        intro t stable
        change (Machine.run true (n+7) (.expr env e, [.declStmt env .const x]) >>= Ret.flow?) t = _
        have budget : n+7 = m+3 + extra e + 1 := by unfold m; omega
        rw [budget, M.bind_apply, path.run t stable, ← M.bind_apply, SharedPrefix.finish]
        rfl⟩
    else none
  | (id, .decl .const x (.arr es), env) => do
    if ready : LinkedBehavior.inRegion (id+1) env x ∧ cost es ≤ n+1 then
      let m := n+1 - cost es
      let args ← elements? peer s env es (m+4)
      let obj := arrayObject args.values
      return ⟨(alloc obj >>= fun a => initVar env x (.obj a) >>= fun _ => pure .normal),
        (local_alloc obj).bind' fun a =>
          (local_initVar (fun _ h => inRegion_owns ready.1 h) _).bind' fun _ => local_pure _, by
        intro t stable
        change (Machine.run true (n+6) (.args env es, [.arrayDone, .declStmt env .const x]) >>= Ret.flow?) t = _
        have budget : n+6 = m+4 + cost es + 1 := by unfold m; omega
        rw [budget, M.bind_apply, args.run t stable, ← M.bind_apply, OrderedMachine.arrayValues,
          OrderedMachine.arrayRun, bind_assoc]
        exact congrFun (M.bind_congr rfl fun a => SharedPrefix.finish env .const x (.obj a) m) t⟩
    else none
  | (_, .expr (.arr es), env) => do
    if ready : cost es ≤ n+1 then
      let m := n+1 - cost es
      let args ← elements? peer s env es (m+4)
      let obj := arrayObject args.values
      return ⟨(alloc obj >>= fun _ => pure .normal), (local_alloc obj).bind' fun _ => local_pure _, by
        intro t stable
        change (Machine.run true (n+6) (.args env es, [.arrayDone, .exprStmt]) >>= Ret.flow?) t = _
        have budget : n+6 = m+4 + cost es + 1 := by unfold m; omega
        rw [budget, M.bind_apply, args.run t stable, ← M.bind_apply, discard]⟩
    else none
  | _ => none

variable {a b : LinkedUnit} {n : Nat}

private theorem stableAfter {m : M w Flow} {R : Addr → Prop}
    (frame : Local (peer+1) R m) {f : Flow} (ok : CoreJS.inRegion peer m s = .ok f t) :
    Stable peer s t := by
  obtain ⟨u, ran, rfl⟩ := inRegion_ok_state ok
  obtain ⟨H, C, rfl, _⟩ := frame _ _ _ _ (Sees.refl rfl) ran
  constructor
  · intro addr outside
    exact (State.cellAt_put {s with region := peer+1} (peer+1) H C addr).trans
      (ite_eq_right outside)
  · intro addr outside
    exact (State.objAt_put {s with region := peer+1} (peer+1) H C addr).trans
      (ite_eq_right outside)

private theorem Reduction.actual (red : Reduction peer s n a) (stable : Stable peer s t)
    {f : Flow} {u : State w} (ok : CoreJS.inRegion a.id red.action t = .ok f u) :
    CoreJS.inRegion a.id (Machine.execStmt true (n+8) a.env a.stmt) t = .ok f u := by
  obtain ⟨v, ran, rfl⟩ := inRegion_ok_state ok
  apply inRegion_of
  rw [red.same {t with region := a.id+1} ⟨stable.cells, stable.heap⟩, ran]

theorem commute (left : Reduction b.id s n a) (right : Reduction a.id s n b)
    (diff : a.id ≠ b.id) {x y : Flow} {u : State w}
    (first : CoreJS.inRegion a.id left.action s = .ok x t)
    (second : CoreJS.inRegion b.id right.action t = .ok y u) :
    Machine.runUnits true (n+8) [a,b] s = Machine.runUnits true (n+8) [b,a] s := by
  obtain ⟨v, first', second'⟩ :=
    local_inRegion_commute diff left.frame right.frame (fun _ h => h) (fun _ h => h) s t u x y first second
  have one := left.actual ⟨fun _ _ => rfl, fun _ _ => rfl⟩ first
  have two := right.actual (stableAfter left.frame first) second
  have one' := right.actual ⟨fun _ _ => rfl, fun _ _ => rfl⟩ first'
  have two' := left.actual (stableAfter right.frame first') second'
  obtain ⟨_, _, _⟩ := a
  obtain ⟨_, _, _⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt] at one two one' two'
  simp only [Machine.runUnits, M.bind_apply, one, two, one', two']

end EsmSplit.Approaches.Operations.MachineDenseSpread

end

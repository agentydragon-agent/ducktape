module

public import Operations.MachineReduction
public import Operations.MachineProjection
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.DenseArraySpread
public import EsmSplit.CoreJS.RegionLocal

public section

/-! Reached-state ArrayAccumulation for primitive literals, own data paths
and spreads of dense string arrays held in lexical cells. This does not infer a host
promise: it checks the actual iterator and index descriptors after the
prefix. An unsupported operand, a possible interference or insufficient
iterator fuel leaves the exchange unproved. -/

namespace EsmSplit.Approaches.Operations.MachineDenseSpread

open CoreJS CoreJS.Machine MachineReduction
open CoreJS.LinkedBehavior (inRegion_owns linkState)

variable {w : World} {s t : State w} {peer : Nat}

private theorem nativeOfStable {v : World} {t : State v} (h : Stable peer s t) (native : NativeArrayIteration s) :
    NativeArrayIteration t := by
  obtain ⟨⟨p, hp, plain, iterator⟩, ⟨q, hq, ordinary, next⟩⟩ := native
  exact ⟨⟨p, (h.heap arrayProto (Nat.zero_ne_add_one _)).trans hp, plain, iterator⟩,
    ⟨q, (h.heap arrayIteratorProto (Nat.zero_ne_add_one _)).trans hq, ordinary, next⟩⟩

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

open MachineProjection (pathExtra Reads)

private def cost : List Expr → Nat
  | [] => 0
  | e :: es => cost es + pathExtra e + 4

private structure Path (peer : Nat) (s : State w) (env : Env) (e : Expr) where
  value : Val
  run : ∀ {v : World} (t : State v), Stable peer s t → Reads t env e (pathExtra e + 1) value

private def path? (peer : Nat) (s : State w) (env : Env) (e : Expr) :
    Option (Path peer s env e) := do
  let path ← MachineProjection.path? (fun a => a.region ≠ peer+1) s env e
  if safe : path.root.region ≠ peer+1 then
    return ⟨path.value, fun t h => path.replay t (h.cells path.root safe) h.heap⟩
  else none

private structure Head (peer : Nat) (s : State w) (env : Env) (e : Expr) (n : Nat) where
  values : List Val
  run : ∀ {v : World} (t : State v), Stable peer s t → ∀ tail k,
    Machine.run true (n + pathExtra e + 3) (.args env (e :: tail), k) t =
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
              intro _ t stable tail k
              change Machine.run true (n+1 + (pathExtra (.var name) + 1))
                (.expr env (.var name), .argHead env true tail :: k) t = _
              rw [path.run t stable, recv]
              apply spreadHead
              rw [snapshot.iterate ((stable.heap addr safe).trans atObj) (nativeOfStable stable native),
                  ite_eq_left enough]⟩
          else none
      else none
    | _ => none
  | .get base key => do
    let path ← path? peer s env (.get base key)
    return ⟨[path.value], by
      intro _ t stable tail k
      rw [show n + pathExtra (.get base key) + 3 = n+1 + (pathExtra (.get base key) + 1) + 1 by omega]
      change Machine.run true (n+1 + (pathExtra (.get base key) + 1))
        (.expr env (.get base key), .argHead env false tail :: k) t = _
      rw [path.run t stable]
      rfl⟩
  | e =>
    match lit : e.literalValue? with
    | none => none
    | some v => some ⟨[v], by
        intro _ t _ tail k
        have zero : pathExtra e = 0 := by cases e <;> simp_all [pathExtra, Expr.literalValue?]
        rw [zero, Nat.add_zero]
        exact congrFun (OrderedMachine.literalHead lit env tail k n) t⟩

private structure Elements (peer : Nat) (s : State w) (env : Env) (es : List Expr) (n : Nat) where
  values : List Val
  run : ∀ {v : World} (t : State v), Stable peer s t → ∀ k,
    Machine.run true (n + cost es + 1) (.args env es, k) t =
      Machine.run true n (.ret (.vals values), k) t

/-- Count expressions, not yielded values: one argTail is saved per
operand. Each spread must finish at the fuel at its own argHead. -/
private def elements? (peer : Nat) (s : State w) (env : Env) :
    (es : List Expr) → (n : Nat) → Option (Elements peer s env es n)
  | [], _ => some ⟨[], by intro _ t _ k; simp only [cost, Nat.add_zero]; rfl⟩
  | e :: es, n => do
    let head ← head? peer s env (n+1 + cost es + 1) e
    let tail ← elements? peer s env es (n+1)
    return ⟨head.values ++ tail.values, by
      intro _ t stable k
      rw [show n + cost (e :: es) + 1 = n+1 + cost es + 1 + pathExtra e + 3 by
        simp only [cost]; omega, head.run t stable, tail.run t stable]
      match tail.values with
      | [] | [_] | _ :: _ :: _ => rfl⟩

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

/-- ArrayAccumulation finishes by allocating the array, then either
initializing its lexical binding or discarding the reference. -/
private def publish (o : Obj) (dest : Option Addr) : M w Flow := do
  let a ← alloc o
  match dest with
  | none => pure .normal
  | some cell => setCell cell (.obj a) >>= fun _ => pure .normal

private structure ArrayStep (peer : Nat) (s : State w) (n : Nat) (u : LinkedUnit) where
  obj : Obj
  dest : Option Addr
  own : ∀ a, dest = some a → a.region = u.id+1
  run : ∀ {v : World} (t : State v), Stable peer s t →
    Machine.execStmt true (n+8) u.env u.stmt t = publish obj dest t

private def arrayStep? (peer : Nat) (s : State w) (n : Nat) :
    (u : LinkedUnit) → Option (ArrayStep peer s n u)
  | (id, .decl .const x (.arr es), env) => do
    if ready : LinkedBehavior.inRegion (id+1) env x ∧ cost es ≤ n+1 then
      let some dest := (env.vars.lookup x).attach | none
      let m := n+1 - cost es
      let args ← elements? peer s env es (m+4)
      let obj := arrayObject args.values
      return ⟨obj, some dest.val, fun a ha => inRegion_owns ready.1 (dest.property.trans ha), by
        intro _ t stable
        change (Machine.run true (n+6) (.args env es, [.arrayDone, .declStmt env .const x]) >>= Ret.flow?) t = _
        have budget : n+6 = m+4 + cost es + 1 := by unfold m; omega
        rw [budget, M.bind_apply, args.run t stable, ← M.bind_apply, OrderedMachine.arrayValues,
          OrderedMachine.arrayRun, bind_assoc]
        rw [M.bind_congr rfl fun a => SharedPrefix.finish env .const x (.obj a) m]
        simp only [initVar, dest.property, publish]
        rfl⟩
    else none
  | (_, .expr (.arr es), env) => do
    if ready : cost es ≤ n+1 then
      let m := n+1 - cost es
      let args ← elements? peer s env es (m+4)
      let obj := arrayObject args.values
      return ⟨obj, none, by simp, by
        intro _ t stable
        change (Machine.run true (n+6) (.args env es, [.arrayDone, .exprStmt]) >>= Ret.flow?) t = _
        have budget : n+6 = m+4 + cost es + 1 := by unfold m; omega
        rw [budget, M.bind_apply, args.run t stable, ← M.bind_apply, discard]
        rfl⟩
    else none
  | _ => none

def reduce? (peer : Nat) (s : State w) (n : Nat) :
    (u : LinkedUnit) → Option (Reduction peer s n u)
  | (id, .decl .const x (.get base key), env) => do
    let e := Expr.get base key
    if ready : LinkedBehavior.inRegion (id+1) env x ∧ pathExtra e ≤ n+3 then
      let path ← path? peer s env e
      let m := n+3 - pathExtra e
      return ⟨(initVar env x path.value >>= fun _ => pure .normal),
        (local_initVar (fun _ h => inRegion_owns ready.1 h) _).bind' fun _ => local_pure _, by
        intro t stable
        have budget : n+8 = m+3 + (pathExtra e + 1) + 1 := by unfold m; omega
        rw [budget]
        exact (path.run t stable).declaration .const x m⟩
    else none
  | u => do
    let plan ← arrayStep? peer s n u
    return ⟨publish plan.obj plan.dest, by
      apply (local_alloc _).bind'
      intro a
      cases h : plan.dest with
      | none => exact local_pure _
      | some c => exact (local_setCell (plan.own c h) _).bind' fun _ => local_pure _, plan.run⟩

/-- Recheck each operand in the state left by the preceding units. Linking
changes the world and display but preserves the binding and object stores,
including the checked iterator and next descriptors. -/
def prefixStep? (s : State World.probe) (n : Nat) (u : LinkedUnit) :
    Option {next // SharedPrefix.Step s n u.id u.env u.stmt next} := do
  let plan ← arrayStep? u.id s n u
  match ok : CoreJS.inRegion u.id (publish plan.obj plan.dest) s with
  | .ok .normal next =>
    return ⟨next, by
      intro w d
      have actual := plan.run {linkState w d s with region := u.id+1}
        ⟨fun _ _ => rfl, fun _ _ => rfl⟩
      simp only [CoreJS.inRegion, modifyState, M.bind_apply] at ok ⊢
      rw [actual]
      simp only [publish, alloc, M.bind_apply, linkState] at ok ⊢
      cases found : s.heap[u.id+1]? with
      | none => rw [found] at ok; contradiction
      | some objects =>
        rw [found] at ok
        cases dest : plan.dest <;> rw [dest] at ok <;> cases ok <;> rfl⟩
  | _ => none

def checkPrefix? := SharedPrefix.checkWith? prefixStep?

end EsmSplit.Approaches.Operations.MachineDenseSpread

end

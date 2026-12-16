module

public import Operations.MachineDeclaration
public import Operations.MachineRead
public import Operations.MachineReduction
public import Operations.MachineProjection
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.DenseArraySpread
public import EsmSplit.CoreJS.RegionLocal
public import EsmSplit.CoreJS.SuspendingFuel
import Operations.MachineWriter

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
    (tail : List Expr) (k : List Frame) (n need : Nat)
    (values : iteratorValues n (Machine.call n) (.obj addr) s = if need ≤ n then .ok vs s else .fuel) :
    Machine.run (n+1) (.ret (.val (.obj addr)), .argHead env true tail :: k) s =
      if need ≤ n then Machine.run n (.args env tail, .argTail vs :: k) s else .fuel := by
  change (Next.over k <$> guarded (do
    let front ← iteratorValues n (Machine.call n) (.obj addr)
    pure (.args env tail, [.argTail front])) >>= Machine.run n) s = _
  by_cases h : need ≤ n <;> simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, values, h, ↓reduceIte] <;> rfl

open MachineProjection (pathExtra Reads)

/-- Extra ArrayAccumulation ticks beyond a literal element. A unary
operator on a literal enters the operand and resumes its frame. -/
private def elementExtra : Expr → Nat
  | .unary .. => 2
  | e => pathExtra e

private def cost : List Expr → Nat
  | [] => 0
  | e :: es => cost es + elementExtra e + 4

private structure Path (peer : Nat) (s : State w) (env : Env) (e : Expr) where
  value : Val
  run : ∀ {v : World} (t : State v), Stable peer s t → Reads t env e (pathExtra e + 1) value

private def path? (peer : Nat) (s : State w) (env : Env) (e : Expr) :
    Option (Path peer s env e) := do
  let path ← MachineProjection.path? (fun a => a.region ≠ peer+1) s env e
  if safe : path.root.region ≠ peer+1 then
    return ⟨path.value, fun t h => path.replay t (h.cells path.root safe) h.heap⟩
  else none

private structure Head (peer : Nat) (s : State w) (env : Env) (e : Expr) where
  values : List Val
  need : Nat
  run : ∀ {v : World} (t : State v), Stable peer s t → ∀ n tail k,
    Machine.run (n + elementExtra e + 3) (.args env (e :: tail), k) t =
      if need ≤ n then Machine.run n (.args env tail, .argTail values :: k) t else .fuel

private def head? (peer : Nat) (s : State w) (env : Env) :
    (e : Expr) → Option (Head peer s env e)
  | .var name => do
    let path ← path? peer s env (.var name)
    return ⟨[path.value], 0, by
      intro _ t stable n tail k
      rw [ite_eq_left (Nat.zero_le n)]
      rw [show n + elementExtra (.var name) + 3 = n+1 + (pathExtra (.var name) + 1) + 1 by
        simp only [elementExtra]; omega]
      change Machine.run (n+1 + (pathExtra (.var name) + 1))
        (.expr env (.var name), .argHead env false tail :: k) t = _
      rw [path.run t stable]
      rfl⟩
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
          return ⟨snapshot.texts.map Val.str, snapshot.texts.length + 1, by
            intro _ t stable n tail k
            change Machine.run (n+1 + (pathExtra (.var name) + 1))
              (.expr env (.var name), .argHead env true tail :: k) t = _
            rw [path.run t stable, recv]
            apply spreadHead
            exact snapshot.iterate ((stable.heap addr safe).trans atObj) (nativeOfStable stable native) _ _⟩
      else none
    | _ => none
  | .unary op arg => do
    let some x := arg.literalValue?.attach | none
    let ⟨v, step⟩ ← MachineProjection.unary? s op x.val
    return ⟨[v], 0, by
      intro _ t _ n tail k
      rw [ite_eq_left (Nat.zero_le n)]
      change Machine.run (n+1 + (1+2))
        (.expr env (.unary op arg), .argHead env false tail :: k) t = _
      rw [step (Reads.literal x.property)]
      rfl⟩
  | .get base key => do
    let path ← path? peer s env (.get base key)
    return ⟨[path.value], 0, by
      intro _ t stable n tail k
      rw [ite_eq_left (Nat.zero_le n)]
      rw [show n + elementExtra (.get base key) + 3 = n+1 + (pathExtra (.get base key) + 1) + 1 by
        simp only [elementExtra]; omega]
      change Machine.run (n+1 + (pathExtra (.get base key) + 1))
        (.expr env (.get base key), .argHead env false tail :: k) t = _
      rw [path.run t stable]
      rfl⟩
  | e =>
    match lit : e.literalValue? with
    | none => none
    | some v => some ⟨[v], 0, by
        intro _ t _ n tail k
        rw [ite_eq_left (Nat.zero_le n)]
        have zero : elementExtra e = 0 := by cases e <;> simp_all [elementExtra, pathExtra, Expr.literalValue?]
        rw [zero, Nat.add_zero]
        exact congrFun (OrderedMachine.literalHead lit env tail k n) t⟩

private structure Elements (peer : Nat) (s : State w) (env : Env) (es : List Expr) where
  values : List Val
  need : Nat
  run : ∀ {v : World} (t : State v), Stable peer s t → ∀ n k,
    Machine.run (n + cost es + 1) (.args env es, k) t =
      if need ≤ n then Machine.run n (.ret (.vals values), k) t else .fuel

/-- With n ticks left after ArrayAccumulation, the head sees n + cost es + 2:
the tail, the empty argument list and the saved argTail. The tail itself
has one extra tick for that argTail. Nested iterator budgets overlap. -/
private def elements? (peer : Nat) (s : State w) (env : Env) :
    (es : List Expr) → Option (Elements peer s env es)
  | [] => some ⟨[], 0, by
      intro _ t _ n k
      simp only [cost, Nat.add_zero, Nat.zero_le, ↓reduceIte]
      rfl⟩
  | e :: es => do
    let head ← head? peer s env e
    let tail ← elements? peer s env es
    let need := max (head.need - (cost es + 2)) (tail.need - 1)
    return ⟨head.values ++ tail.values, need, by
      intro _ t stable n k
      rw [show n + cost (e :: es) + 1 = n+1 + cost es + 1 + elementExtra e + 3 by
        simp only [cost]; omega, head.run t stable]
      by_cases enough : need ≤ n
      · rw [ite_eq_left enough, ite_eq_left (show head.need ≤ n+1 + cost es + 1 by unfold need at enough; omega),
          tail.run t stable, ite_eq_left (show tail.need ≤ n+1 by unfold need at enough; omega)]
        match tail.values with
        | [] | [_] | _ :: _ :: _ => rfl
      · rw [ite_eq_right enough]
        split
        · rw [tail.run t stable, ite_eq_right (show ¬tail.need ≤ n+1 by unfold need at enough; omega)]
        · rfl⟩

private theorem discard (vs : List Val) (n : Nat) :
    (Machine.run (n+2) (.ret (.vals vs), [.arrayDone, .exprStmt]) >>= Ret.flow? : M w Flow) =
      (if n = 0 then alloc (arrayObject vs) >>= fun _ => outOfFuel else alloc (arrayObject vs) >>= fun _ => pure .normal) := by
  have step : (Machine.run (n+2) (.ret (.vals vs), [.arrayDone, .exprStmt]) : M w Ret) =
      (Next.over [.exprStmt] <$> guarded (do give (.val (.obj (← alloc (arrayObject vs))))) >>=
        Machine.run (n+1)) := by
    match vs with
    | [] | [_] | _ :: _ :: _ => rfl
  rw [step]
  funext t
  cases n <;> simp only [Nat.succ_ne_zero, ↓reduceIte, map_eq_pure_bind, guarded, attempt, M.bind_apply, alloc] <;>
    cases t.heap[t.region]? <;> rfl

/-- ArrayAccumulation finishes by allocating the array, then either
storing its reference in the checked binding or discarding it. -/
private def publish (o : Obj) (dest : Option Addr) : M w Flow := do
  let a ← alloc o
  match dest with
  | none => pure .normal
  | some cell => setCell cell (.obj a) >>= fun _ => pure .normal

/-- [PutValue](https://tc39.es/ecma262/#sec-putvalue) needs a live mutable
binding for var. Lexical declarations use BindingInitialization instead. -/
private def store? (kind : DeclKind) (s : State w) (c : Addr) :
    Option (PLift (kind = .var → ∃ old, s.cellAt c = some ⟨some old, true⟩)) :=
  if h : kind = .var then
    match s.cellAt c with
    | some ⟨some old, true⟩ => some ⟨fun _ => ⟨old, rfl⟩⟩
    | _ => none
  else some ⟨fun eq => (h eq).elim⟩

private theorem declare {env : Env} {kind : DeclKind} {x : Name} {c : Addr}
    (bound : env.vars.lookup x = some c)
    (live : kind = .var → ∃ old, s.cellAt c = some ⟨some old, true⟩)
    (o : Obj) (n : Nat) :
    (OrderedMachine.arrayRun env kind x o (n+2) >>= Ret.flow?) s =
      if n = 0 then (alloc o >>= fun _ => outOfFuel) s else publish o (some c) s := by
  rw [OrderedMachine.arrayRun, bind_assoc]
  simp only [publish, M.bind_apply]
  cases made : alloc o s with
  | ok a t =>
    have store : (if kind == .var then writeVar env x (.obj a) else initVar env x (.obj a)) t =
        .ok () (t.assign c (.obj a)) := by
      split
      · rename_i var
        obtain ⟨old, valid⟩ := live (beq_iff_eq.mp var)
        apply MachineWriter.writeLive (old := old) bound
        unfold alloc at made
        split at made <;> cases made
        exact valid
      · simp only [initVar, bound]; rfl
    change ((Next.over [] <$> guarded (do
        if kind == .var then writeVar env x (.obj a) else initVar env x (.obj a)
        give (.flow .normal))) >>= Machine.run n >>= Ret.flow?) t = _
    cases kind <;>
      simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, beq_iff_eq, reduceCtorEq, ↓reduceIte] at store ⊢ <;>
      rw [store] <;> cases n <;> rfl
  | _ => cases n <;> rfl

/-- Two ticks reach the arguments, one ends them, and two more allocate
and bind or discard the result. The final stop needs one more tick.
At exactly five plus the operand cost, allocation can still fail. -/
private structure ArrayStep (peer : Nat) (s : State w) (u : LinkedUnit) where
  obj : Obj
  dest : Option Addr
  own : ∀ a, dest = some a → a.region = u.id+1
  frames : Nat
  need : Nat
  run : ∀ {v : World} (t : State v), Stable peer s t →
    (∀ a, dest = some a → t.cellAt a = s.cellAt a) → ∀ n : Nat,
    Machine.execStmt (n + frames + 5) u.env u.stmt t =
      if need ≤ n+2 then
        if n = 0 then (alloc obj >>= fun _ => outOfFuel) t else publish obj dest t
      else .fuel

private def arrayStep? (peer : Nat) (s : State w) :
    (u : LinkedUnit) → Option (ArrayStep peer s u)
  | (id, .decl kind x e, env) => do
    if ready : LinkedBehavior.inRegion (id+1) env x then
      let some dest := (env.vars.lookup x).attach | none
      let ⟨live⟩ ← store? kind s dest.val
      have own := fun a (ha : some dest.val = some a) => inRegion_owns ready (dest.property.trans ha)
      match expr : e with
      | .arr es =>
        let args ← elements? peer s env es
        return ⟨arrayObject args.values, some dest.val, own,
          cost es, args.need, by
          intro _ t stable same n
          simp only [LinkedUnit.stmt, LinkedUnit.env, expr]
          change (Machine.run (n + cost es + 3) (.args env es, [.arrayDone, .declStmt env kind x]) >>= Ret.flow?) t = _
          rw [show n + cost es + 3 = n+2 + cost es + 1 by omega, M.bind_apply, args.run t stable]
          by_cases h : args.need ≤ n+2
          · rw [ite_eq_left h, ite_eq_left h, ← M.bind_apply, OrderedMachine.arrayValues (kind := kind)]
            apply declare dest.property
            rw [same dest.val rfl]
            exact live
          · rw [ite_eq_right h, ite_eq_right h]⟩
      | _ =>
        -- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation):
        -- the literal plan retains elisions and counts the empty argument step.
        let some ⟨(frames + 1, obj), hit⟩ := (OrderedMachine.array? e).attach | none
        return ⟨obj, some dest.val, own, frames, 0, by
          intro _ t _ same n
          simp only [LinkedUnit.stmt, LinkedUnit.env]
          rw [ite_eq_left (Nat.zero_le _), show n + frames + 5 = n + 2 + (frames + 1) + 2 by omega,
            OrderedMachine.arrayDecl hit, Nat.add_sub_cancel]
          apply declare dest.property
          rw [same dest.val rfl]
          exact live⟩
    else none
  | (_, .expr (.arr es), env) => do
    let args ← elements? peer s env es
    return ⟨arrayObject args.values, none, by simp, cost es, args.need, by
      intro _ t stable _ n
      change (Machine.run (n + cost es + 3) (.args env es, [.arrayDone, .exprStmt]) >>= Ret.flow?) t = _
      rw [show n + cost es + 3 = n+2 + cost es + 1 by omega, M.bind_apply, args.run t stable]
      by_cases h : args.need ≤ n+2
      · rw [ite_eq_left h, ite_eq_left h, ← M.bind_apply, discard]
        cases n <;> rfl
      · rw [ite_eq_right h, ite_eq_right h]⟩
  | _ => none

private theorem ArrayStep.enough {u : LinkedUnit} (plan : ArrayStep peer s u) {n : Nat}
    (diff : u.id ≠ peer) (frames : plan.frames ≤ n+1) (iterator : plan.need ≤ n+5 - plan.frames)
    {v : World} (t : State v) (stable : Stable peer s t) :
    Machine.execStmt (n+8) u.env u.stmt t = publish plan.obj plan.dest t := by
  let m := n+3 - plan.frames
  rw [show n+8 = m + plan.frames + 5 by unfold m; omega,
    plan.run t stable (fun a ha => stable.cells a (by rw [plan.own a ha]; omega)),
    ite_eq_left (show plan.need ≤ m+2 by unfold m; omega), ite_eq_right (show m ≠ 0 by unfold m; omega)]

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
    let plan ← arrayStep? peer s u
    if ready : u.id ≠ peer ∧ plan.frames ≤ n+1 ∧ plan.need ≤ n+5 - plan.frames then
      return ⟨publish plan.obj plan.dest, by
        apply (local_alloc _).bind'
        intro a
        cases h : plan.dest with
        | none => exact local_pure _
        | some c => exact (local_setCell (plan.own c h) _).bind' fun _ => local_pure _,
        plan.enough ready.1 ready.2.1 ready.2.2⟩
    else none

/-- For a checked allocation, the five-tick boundary always exhausts
fuel. At larger budgets only the iterator tests can still fail. -/
private def linked? {s : State World.probe} {u : LinkedUnit} (plan : ArrayStep u.id s u) :
    Option {next // ∀ n w d,
      CoreJS.inRegion u.id (Machine.execStmt (n + plan.frames + 5) u.env u.stmt) (linkState w d s) =
        if 0 < n ∧ plan.need ≤ n+2 then .ok .normal (linkState w d next) else .fuel} := do
  match ok : CoreJS.inRegion u.id (publish plan.obj plan.dest) s with
  | .ok .normal next =>
    return ⟨next, by
      intro n w d
      have actual := plan.run {linkState w d s with region := u.id+1}
        ⟨fun _ _ => rfl, fun _ _ => rfl⟩ (fun _ _ => rfl) n
      simp only [CoreJS.inRegion, modifyState, M.bind_apply] at ok ⊢
      rw [actual]
      by_cases enough : plan.need ≤ n+2
      · rw [ite_eq_left enough]
        simp only [publish, alloc, M.bind_apply, linkState] at ok ⊢
        cases found : s.heap[u.id+1]? with
        | none => rw [found] at ok; contradiction
        | some objects =>
          rw [found] at ok
          cases dest : plan.dest <;> rw [dest] at ok <;> cases ok <;>
            cases n <;> simp only [enough, and_true, Nat.lt_add_one_iff, Nat.zero_le,
              Nat.lt_irrefl, Nat.succ_ne_zero, ↓reduceIte] <;> rfl
      · rw [ite_eq_right enough, ite_eq_right (fun h => enough h.2)]⟩
  | _ => none

/-- Arrays and declarations use the same linked statement certificate. -/
abbrev UnitBudget := MachineDeclaration.Budget

/-- ArrayAccumulation takes two entry steps and an empty argument step
in addition to the operand frames. Its remaining budget must cover both
the iterator requirements and the three steps to publish and stop. -/
def arrayBudget? (s : State World.probe) (u : LinkedUnit) : Option (UnitBudget s u) := do
  let plan ← arrayStep? u.id s u
  let ⟨next, run⟩ ← linked? plan
  let threshold := plan.frames + 3 + max 3 plan.need
  return ⟨threshold, next, by
    intro fuel w _ d
    by_cases large : plan.frames + 5 ≤ fuel
    · obtain ⟨m, rfl⟩ := Nat.exists_eq_add_of_le large
      rw [show plan.frames + 5 + m = m + plan.frames + 5 by omega, run]
      by_cases h : 0 < m ∧ plan.need ≤ m+2
      · rw [ite_eq_left h, ite_eq_right (show ¬m + plan.frames + 5 < threshold by unfold threshold; omega)]
      · rw [ite_eq_right h, ite_eq_left (show m + plan.frames + 5 < threshold by unfold threshold; omega)]
    · have small := run 0 w d
      rw [ite_eq_right (show ¬(0 < 0 ∧ plan.need ≤ 0+2) by omega)] at small
      rw [ite_eq_left (show fuel < threshold by unfold threshold; omega)]
      have le : (CoreJS.inRegion u.id (Machine.execStmt fuel u.env u.stmt) : M w Flow) ⊑
          CoreJS.inRegion u.id (Machine.execStmt (0 + plan.frames + 5) u.env u.stmt) := by
        have mono := Machine.Suspending.mono (W := w) fuel (0 + plan.frames + 5) (by omega)
        unfold CoreJS.inRegion Machine.execStmt
        repeat' first | exact mono.run _ | mono_step
      exact (le (linkState w d s)).elim id (·.trans small)⟩

/-- Closed [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
syntax: string tables and scalar literals, with at least one declaration
spreading a binding. The machine checks each binding and its live array
descriptors at the point of use, including reused spread results. -/
def closedSpread (units : List LinkedUnit) : Bool := Id.run do
  let mut declared := false
  for u in units do
    let (binding, expr) ← match u.stmt with
      | .decl .const _ e => pure (true, e)
      | .expr e => pure (false, e)
      | _ => return false
    match expr with
    | .str _ | .num _ => pure ()
    | .arr es =>
      for arg in es do
        match arg with
        | .str _ => pure ()
        | .spreadArg (.var _) => declared := declared || binding
        | _ => return false
    | _ => return false
  return declared

end EsmSplit.Approaches.Operations.MachineDenseSpread

end

module

public import Operations.EffectBridge
public import Operations.OrderedMachine
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.CellFootprint
public import EsmSplit.CoreJS.ExactProjectedSwap
public import EsmSplit.CoreJS.LinkedPivotCheck

public section

namespace EsmSplit.Approaches.Operations.MachineExchange

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine

variable {w : World}

theorem append (fuel : Nat) (pre tail : List LinkedUnit) :
    (Machine.runUnits true fuel (pre ++ tail) : M w Unit) =
      (Machine.runUnits true fuel pre >>= fun _ => Machine.runUnits true fuel tail) := by
  induction pre with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.cons_append, Machine.runUnits, ih, bind_assoc]

/-- The unit always initializes a single cell. In particular, it cannot
invoke code, enqueue a job or inspect an earlier suspended activation. -/
structure Write (u : LinkedUnit) where
  cell : Addr
  value : Val
  primitive : ∀ a, value ≠ .obj a
  step : ∀ (w : World) n (s : State w),
    CoreJS.inRegion u.id (Machine.execStmt true (n+8) u.env u.stmt) s =
      .ok .normal {s.assign cell value with region := 0}

private theorem literalPrimitive {e : Expr} {v : Val} (lit : e.literalValue? = some v) :
    ∀ obj, v ≠ .obj obj := by
  cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;>
    subst v <;> simp

private def write? : (u : LinkedUnit) → Option (Write u)
  | (id, .decl kind x e, env) => do
    if lexical : kind ≠ .var then
      match lit : e.literalValue?, dest : env.vars.lookup x with
      | some v, some a =>
        return ⟨a, v, literalPrimitive lit, by
          intro w n s
          simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, OrderedMachine.literal lit]
          rw [SharedPrefix.finish env kind x v (n+3)]
          cases kind with
          | var => contradiction
          | let_ | «const» =>
            simp only [initVar, dest]
            rfl⟩
      | _, _ => none
    else none
  | _ => none

/-- A closed scalar initializer leaves every machine state untouched, including
the continuation and pending jobs. Count its exact cost so a crossing cannot
turn fuel exhaustion into a successful write. -/
structure Scalar (w : World) (e : Expr) where
  value : Val
  cost : Nat
  run : ∀ env k n, (Machine.run true (n+cost) (.expr env e, k) : M w Ret) =
    Machine.run true n (.ret (.val value), k)

namespace Scalar

variable {e a b : Expr}

private def literal {v : Val} (hit : e.literalValue? = some v) : Scalar w e :=
  ⟨v, 1, by
    intro env k n
    cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at hit <;>
      subst hit <;> rfl⟩

/-- Local unary operators do not use the special typeof identifier path
or inspect the heap. Only successful applications supply a value. -/
private def unary (s : State w) (op : UnOp) (safe : localUnaryOperand op a = true)
    (x : Scalar w a) {v : Val} (ok : unop s op x.value = .ok v) : Scalar w (.unary op a) :=
  ⟨v, x.cost + 2, by
    intro env k n
    have enter : (Machine.run true (n + (x.cost + 2)) (.expr env (.unary op a), k) : M w Ret) =
        Machine.run true (n+1+x.cost) (.expr env a, .unaryOperand op :: k) := by
      rw [show n + (x.cost + 2) = n+1+x.cost+1 by omega]
      rcases localUnaryOperand_ops safe with rfl | rfl | rfl <;> rfl
    rw [enter, x.run]
    funext t
    have result : unop t op x.value = .ok v := by
      rcases localUnaryOperand_ops safe with rfl | rfl | rfl <;> exact ok
    change ((Next.over k <$> guarded (do give (.val (← lift (unop (← getState) op x.value))))) >>=
      Machine.run true n) t = _
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, getState, result]
    rfl⟩

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator):
evaluate the left then right operand. Only use the direct primitive path;
object addition can call user code in ToPrimitive. -/
private def binary (op : BinOp) (x : Scalar w a) (y : Scalar w b)
    (direct : objectAddition op x.value y.value = false) {v : Val}
    (ok : binop op x.value y.value w.hostObject = .ok v) : Scalar w (.binary op a b) :=
  ⟨v, x.cost + y.cost + 3, by
    intro env k n
    rw [show n + (x.cost + y.cost + 3) = n+1+y.cost+1+x.cost+1 by omega]
    change Machine.run true (n+1+y.cost+1+x.cost) (.expr env a, .binaryLeft env op b :: k) = _
    rw [x.run]
    change Machine.run true (n+1+y.cost) (.expr env b, .binaryRight op x.value :: k) = _
    rw [y.run]
    change (Next.over k <$> guarded (do give (.val (← applyBinary (Machine.call true n)
      op x.value y.value)))) >>= Machine.run true n = _
    simp only [applyBinary, direct, Bool.false_eq_true, ↓reduceIte, ok]
    rfl⟩

def check? (s : State w) : (e : Expr) → Option (Scalar w e)
  | .unary op a => do
    if safe : localUnaryOperand op a then
      let x ← check? s a
      match ok : unop s op x.value with
      | .ok _ => return unary s op safe x ok
      | _ => none
    else none
  | .binary op a b => do
    guard (Expr.binary op a b).literalArithmetic
    let x ← check? s a
    let y ← check? s b
    if direct : objectAddition op x.value y.value = false then
      match ok : binop op x.value y.value w.hostObject with
      | .ok _ => return binary op x y direct ok
      | _ => none
    else none
  | e => match hit : e.literalValue? with
    | some _ => some (literal hit)
    | none => none

theorem finish (x : Scalar w e) (env : Env) (kind : DeclKind) (name : Name)
    {n : Nat} (enough : x.cost ≤ n+4) :
    (Machine.execStmt true (n+8) env (.decl kind name e) : M w Flow) =
      ((if kind == .var then writeVar env name x.value else initVar env name x.value) >>=
        fun _ => pure .normal) := by
  change (Machine.run true (n+7) (.expr env e, [.declStmt env kind name]) >>= Ret.flow?) = _
  rw [show n+7 = n+4-x.cost+3+x.cost by omega, x.run, SharedPrefix.finish]

end Scalar

private theorem writeLive {env : Env} {x : Name} {dest : Addr} {s : State w} {old : Val}
    (lookup : env.vars.lookup x = some dest) (active : s.cellAt dest = some ⟨some old, true⟩) (v : Val) :
    writeVar env x v s = .ok () (s.assign dest v) := by
  simp only [writeVar, lookup, M.bind_apply, getState, active]
  rfl

private theorem aliasStep {id : Nat} {kind : DeclKind} {x source : Name} {env : Env} {dest src : Addr}
    (destLookup : env.vars.lookup x = some dest)
    (sourceLookup : env.vars.lookup source = some src) (n : Nat) (s : State w) (v : Val)
    (initialized : (s.cellAt src).bind Binding.value = some v)
    (writable : kind = .var → ∃ old, s.cellAt dest = some ⟨some old, true⟩) :
    CoreJS.inRegion id (Machine.execStmt true (n+8) env (.decl kind x (.var source))) s =
      .ok .normal {s.assign dest v with region := 0} := by
  have readLive (t : State w) (live : (t.cellAt src).bind Binding.value = some v) :
      readVar env source t = .ok v t := by
    obtain ⟨⟨stored, mutable⟩, cell, valueLive⟩ := Option.bind_eq_some_iff.mp live
    cases stored with
    | none => simp at valueLive
    | some found =>
      have equal : found = v := by simpa [cell] using valueLive
      subst found
      simp [readVar, sourceLookup, M.bind_apply, getState, cell]
      rfl
  unfold CoreJS.inRegion
  simp only [M.bind_apply, modifyState]
  have live : (({s with region := id + 1} : State w).cellAt src).bind Binding.value = some v := by
    simpa [State.cellAt] using initialized
  rw [SharedPrefix.aliasInitializer (readLive _ live) kind x n]
  cases kind with
  | var =>
    obtain ⟨old, active⟩ := writable rfl
    have ready : ({s with region := id + 1} : State w).cellAt dest = some ⟨some old, true⟩ := active
    simp only [BEq.rfl, ↓reduceIte, M.bind_apply, writeLive destLookup ready v]
    rfl
  | let_ | «const» =>
    simp only [initVar, destLookup]
    rfl

/-- A constant call depends on one live binding and its closure in the reached heap. -/
structure ReachedWrite (u : LinkedUnit) (n : Nat) (s : State w) where
  cell : Addr
  source : Addr
  value : Val
  origin : ∀ a, value = .obj a → (s.cellAt source).bind Binding.value = some (.obj a)
  step : ∀ (t : State w), t.cellAt source = s.cellAt source → t.heap = s.heap →
    inRegion u.id (Machine.execStmt true (n+8) u.env u.stmt) t =
      .ok .normal {t.assign cell value with region := 0}

/-- The linked call must still target an ordinary non-proxy closure, with
no parameters or allocations, whose entire body returns a number. -/
private def reachedWrite? (n : Nat) (s : State w) : (u : LinkedUnit) → Option (ReachedWrite u n s)
  | (id, .decl .const x (.call (.var f) []), env) => do
    let some src := env.vars.lookup f | none
    let some dest := env.vars.lookup x | none
    if linked : env.vars.lookup f = some src ∧ env.vars.lookup x = some dest ∧ dest ≠ src then
      match cell : s.cellAt src with
      | some ⟨some (.obj a), mutable⟩ =>
        match found : s.objAt a with
        | some o =>
          match plain : o.proxy, code : o.code with
          | none, some (.closure (.mk _ .normal _ [] [.ret (.num value)] _) _ []) =>
            if enough : 8 ≤ n then
              return ⟨dest, src, .num value, by simp, by
                intro t same heap
                let localState := { t with region := id + 1 }
                have live : localState.cellAt src = some ⟨some (.obj a), mutable⟩ := same.trans cell
                have obj : localState.objAt a = some o := by
                  simp only [localState, State.objAt, heap]
                  exact found
                have call := SharedPrefix.constantInitializer linked.1 live obj plain code x (n-8)
                rw [show n-8+16 = n+8 by omega] at call
                unfold CoreJS.inRegion
                simp only [M.bind_apply, modifyState, LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env]
                rw [call]
                simp only [initVar, linked.2.1, M.bind_apply]
                rfl⟩
            else none
          | _, _ => none
        | none => none
      | _ => none
    else none
  | _ => none

/-- A reached initializer may read the listed live bindings and inspect
the existing heap. Its only effect is one cell assignment and the normal
region reset: no allocation, host action, new job or change to a saved
activation. An object reference can only be copied from a declared read. -/
structure LocalEffect (u : LinkedUnit) (n : Nat) (s : State w) where
  reads : List Addr
  cell : Addr
  value : Val
  escape : ∀ a, value = .obj a →
    ∃ src ∈ reads, (s.cellAt src).bind Binding.value = some (.obj a)
  step : ∀ (t : State w), CellsAgree (· ∈ reads) t s → t.heap = s.heap →
    inRegion u.id (Machine.execStmt true (n+8) u.env u.stmt) t =
      .ok .normal {t.assign cell value with region := 0}

variable {a b : LinkedUnit} {n : Nat} {s : State w}

/-- Read/read sharing is harmless, including two aliases of one object. -/
abbrev Independent (x : LocalEffect a n s) (y : LocalEffect b n s) : Prop :=
  x.cell ≠ y.cell ∧ y.cell ∉ x.reads ∧ x.cell ∉ y.reads

theorem commuteIndependent (x : LocalEffect a n s) (y : LocalEffect b n s)
    (safe : Independent x y) :
    Machine.runUnits true (n+8) [a, b] s = Machine.runUnits true (n+8) [b, a] s := by
  have kept (reads : List Addr) (cell : Addr) (value : Val) (free : cell ∉ reads) :
      CellsAgree (· ∈ reads) {s.assign cell value with region := 0} s := by
    intro addr member
    exact State.cellAt_assign_other s cell value addr (fun h => free (h ▸ member))
  have one := x.step s (.refl _ _) rfl
  have two := y.step s (.refl _ _) rfl
  have twoAfter := y.step _ (kept _ _ x.value safe.2.2) rfl
  have oneAfter := x.step _ (kept _ _ y.value safe.2.1) rfl
  obtain ⟨i, stmtA, envA⟩ := a
  obtain ⟨j, stmtB, envB⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at one two twoAfter oneAfter
  have states :
      {({s.assign x.cell x.value with region := 0}).assign y.cell y.value with region := 0} =
        {({s.assign y.cell y.value with region := 0}).assign x.cell x.value with region := 0} := by
    simpa only [State.assign] using
      congrArg (fun t : State w => {t with region := 0})
        (s.assign_comm x.cell y.cell x.value y.value safe.1)
  simp only [Machine.runUnits, M.bind_apply, one, two, twoAfter, oneAfter]
  rw [states]

def Write.effect (x : Write a) (n : Nat) (s : State w) : LocalEffect a n s :=
  ⟨[], x.cell, x.value, fun a h => (x.primitive a h).elim, fun t _ _ => x.step w n t⟩

def ReachedWrite.effect (x : ReachedWrite a n s) : LocalEffect a n s :=
  ⟨[x.source], x.cell, x.value, fun a h => ⟨x.source, by simp, x.origin a h⟩,
    fun t agree => x.step t (agree _ (by simp))⟩

theorem commuteReached {a b : LinkedUnit} {n : Nat} {s : State w}
    (x : ReachedWrite a n s) (y : Write b)
    (destDifferent : x.cell ≠ y.cell) (sourceDifferent : x.source ≠ y.cell) :
    (Machine.runUnits true (n+8) [a, b] : M w Unit) s =
      Machine.runUnits true (n+8) [b, a] s := by
  apply commuteIndependent x.effect (y.effect n s)
  exact ⟨destDifferent, by simp [ReachedWrite.effect, Write.effect, Ne.symm sourceDifferent],
    by simp [Write.effect]⟩

/-- A linked identifier initializer reads its source via
[GetValue](https://tc39.es/ecma262/#sec-getvalue). For a hoisted var,
[PutValue](https://tc39.es/ecma262/#sec-putvalue) also consults the
destination binding. Require a live mutable cell and keep it in the
footprint; lexical initialization only needs the source. -/
private def aliasEffect? (n : Nat) (s : State w) : (u : LinkedUnit) → Option (LocalEffect u n s)
  | (id, .decl kind x (.var source), env) => do
    let some dest := env.vars.lookup x | none
    let some src := env.vars.lookup source | none
    let some v := (s.cellAt src).bind Binding.value | none
    if linked : env.vars.lookup x = some dest ∧ env.vars.lookup source = some src ∧
        (s.cellAt src).bind Binding.value = some v then
      if lexical : kind ≠ .var then
        return ⟨[src], dest, v, fun _ eq => ⟨src, by simp, eq ▸ linked.2.2⟩, fun t agree _ =>
          aliasStep linked.1 linked.2.1 n t v (by rw [agree src (by simp), linked.2.2])
            (fun h => (lexical h).elim)⟩
      else
        match ready : s.cellAt dest with
        | some ⟨some old, true⟩ =>
          return ⟨[src, dest], dest, v, fun _ eq => ⟨src, by simp, eq ▸ linked.2.2⟩, fun t agree _ =>
            aliasStep linked.1 linked.2.1 n t v (by rw [agree src (by simp), linked.2.2])
              (fun _ => ⟨old, (agree dest (by simp)).trans ready⟩)⟩
        | _ => none
    else none
  | _ => none

/-- A scalar has no input bindings. [PutValue](https://tc39.es/ecma262/#sec-putvalue)
on a hoisted var still requires a live, mutable destination, so keep that
binding in the reads. Lexical initialization needs no such read. -/
private def scalarEffect? (n : Nat) (s : State w) : (u : LinkedUnit) → Option (LocalEffect u n s)
  | (id, .decl kind name e, env) => do
    let scalar ← Scalar.check? s e
    match dest : env.vars.lookup name with
    | some cell =>
      if ok : scalar.cost ≤ n+4 ∧ (scalar.value matches .obj _) = false then
        have primitive (a : Addr) (h : scalar.value = .obj a) : False := by
          have := ok.2
          simp [h] at this
        have finish := scalar.finish env kind name ok.1
        if lexical : kind ≠ .var then
          return ⟨[], cell, scalar.value, fun a h => (primitive a h).elim, by
            intro t _ _
            simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, finish]
            cases kind with
            | var => contradiction
            | let_ | «const» =>
              simp only [initVar, dest]
              rfl⟩
        else
          match live : s.cellAt cell with
          | some ⟨some old, true⟩ =>
            return ⟨[cell], cell, scalar.value, fun a h => (primitive a h).elim, by
              intro t same _
              have active : ({t with region := id+1} : State w).cellAt cell = some ⟨some old, true⟩ :=
                (same cell (by simp)).trans live
              simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, finish]
              have varKind : kind = .var := by cases kind <;> simp_all
              simp only [varKind, BEq.rfl, ↓reduceIte, CoreJS.inRegion, M.bind_apply, modifyState]
              rw [writeLive dest active]
              rfl⟩
          | _ => none
      else none
    | none => none
  | _ => none

def effect? (n : Nat) (s : State w) (u : LinkedUnit) : Option (LocalEffect u n s) :=
  scalarEffect? n s u <|> aliasEffect? n s u <|> ((reachedWrite? n s u).map (·.effect))

/-- Lift the structural non-conflict rule to the suspending machine.
The two LocalEffects supply the actual step at the reached state. -/
theorem commuteFootprints (B : UnitSummaries) (i j : Nat)
    (x : LocalEffect a n s) (y : LocalEffect b n s)
    (left : EffectBridge.Covers B i a x.cell x.reads)
    (right : EffectBridge.Covers B j b y.cell y.reads)
    (linked : EffectBridge.Resolves a.env (B.stmt i) b.env (B.stmt j))
    (clear : B.conflict i j = false) :
    Machine.runUnits true (n+8) [a, b] s = Machine.runUnits true (n+8) [b, a] s :=
  commuteIndependent x y (EffectBridge.separate left right linked clear)

private def checkRows? (B : UnitSummaries) (i j : Nat)
    (x : LocalEffect a n s) (y : LocalEffect b n s) :
    Option (PLift (Machine.runUnits true (n+8) [a, b] s =
      Machine.runUnits true (n+8) [b, a] s)) := do
  let ⟨safe⟩ ← EffectBridge.check? B i j a b x.cell y.cell x.reads y.reads
  return ⟨commuteIndependent x y safe⟩

private def independent? (rows : Option UnitSummaries) (a b : LinkedUnit) (n : Nat) (s : State w) :
    Option (PLift (Machine.runUnits true (n+8) [a, b] s =
      Machine.runUnits true (n+8) [b, a] s)) := do
  let x ← effect? n s a
  let y ← effect? n s b
  if let some B := rows then
    checkRows? B a.id b.id x y
  else
    if a.env.vars == b.env.vars then
      if let (some left, some right) := (EffectBridge.derive? a.stmt, EffectBridge.derive? b.stmt) then
        return ← checkRows? [left, right] 0 1 x y
    if safe : Independent x y then return ⟨commuteIndependent x y safe⟩ else none

/-- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
for a dense pair with one identifier and one primitive literal. The literal
cannot observe the read. Preserve element order and propagate an abrupt
GetValue before allocation, including when the first value is on the stack. -/
private theorem mixedPair {e : Expr} {v : Val} (lit : e.literalValue? = some v)
    (env : Env) (x source : Name) (first : Bool) (n : Nat) :
    (Machine.execStmt true (n+12) env (.decl .const x
      (.arr (if first then [.var source, e] else [e, .var source]))) : M w Flow) =
      ((readVar env source >>= fun value => OrderedMachine.arrayRun env .const x
        (arrayObject (if first then [value, v] else [v, value])) (n+1)) >>= Ret.flow?) := by
  unfold Machine.execStmt
  apply M.bind_congr _ (fun _ => rfl)
  let k := [Frame.arrayDone, .declStmt env .const x]
  cases first with
  | true =>
    change (Next.over (.argHead env false [e] :: k) <$> guarded (do give (.val (← readVar env source))) >>=
      Machine.run true (n+8)) = _
    funext s
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases readVar env source s with
    | ok a t =>
      change Machine.run true (n+7) (.args env [e], .argTail [a] :: k) t = _
      rw [OrderedMachine.literalHead lit env [] _ (n+4)]
      exact congrFun (OrderedMachine.arrayValues env x [a, v] n) t
    | _ => rfl
  | false =>
    change Machine.run true (n+10) (.args env [e, .var source], k) = _
    rw [OrderedMachine.literalHead lit env [.var source] k (n+7)]
    change (Next.over (.argHead env false [] :: .argTail [v] :: k) <$> guarded
      (do give (.val (← readVar env source))) >>= Machine.run true (n+5)) = _
    funext s
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases readVar env source s with
    | ok b t => exact congrFun (OrderedMachine.arrayValues env x [v, b] n) t
    | _ => rfl

/-- Array allocation and its scalar peer write only their own unit region.
A lexical element can read any binding outside the peer's region. -/
private def arrayLocal? (w : World) (n peer : Nat) : (u : LinkedUnit) →
    Option (PLift (Local (u.id+1) (fun c => c.region ≠ peer+1)
      (Machine.execStmt true (n+8) u.env u.stmt : M w Flow)))
  | (id, .decl .const x e, env) => do
    if own : LinkedBehavior.inRegion (id+1) env x then
      have finish (v : Val) (k : Nat) :
          Local (id+1) (fun c => c.region ≠ peer+1)
            (Machine.run true (k+3) (.ret (.val v), [.declStmt env .const x]) >>= Ret.flow? : M w Flow) := by
        rw [SharedPrefix.finish]
        exact (local_initVar (fun _ h => inRegion_owns own h) _).bind' fun _ => local_pure _
      have array (obj : Obj) (k : Nat) :
          Local (id+1) (fun c => c.region ≠ peer+1)
            (OrderedMachine.arrayRun env .const x obj (k+4) >>= Ret.flow? : M w Flow) := by
        rw [OrderedMachine.arrayRun, bind_assoc]
        exact (local_alloc _).bind' fun a => finish (.obj a) k
      let mixed? (source : Name) (operand : Expr) (first : Bool)
          (shape : e = .arr (if first then [.var source, operand] else [operand, .var source])) :
          Option (PLift (Local (id+1) (fun c => c.region ≠ peer+1)
            (Machine.execStmt true (n+8) env (.decl .const x e) : M w Flow))) := do
        match lit : operand.literalValue? with
        | none => none
        | some _ =>
          if safe : (env.vars.lookup source).any (fun c => c.region != peer+1) ∧ 7 ≤ n then
            return ⟨by
              rw [shape, show n+8 = n-7+3+12 by omega, mixedPair lit, bind_assoc]
              apply (local_readVar _).bind'
              · intro value
                exact array _ (n-7)
              · intro c found
                exact .inl (by simpa [found] using safe.1)⟩
          else none
      match shape : e with
      | .arr [.var source, operand] => mixed? source operand true shape
      | .arr [operand, .var source] => mixed? source operand false shape
      | .arr [.var source] =>
        if safe : (env.vars.lookup source).any (fun c => c.region != peer+1) ∧ 3 ≤ n then
          return ⟨by
            simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, shape, OrderedMachine.readArray, bind_assoc]
            apply (local_readVar _).bind'
            · intro v
              rw [show n+1 = n-3+4 by omega]
              exact array _ _
            · intro c found
              exact .inl (by simpa [found] using safe.1)⟩
        else none
      | .num v => return ⟨by
          simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, shape]
          rw [OrderedMachine.literal (e := .num v) (v := .num v) rfl]
          exact finish _ (n+3)⟩
      | _ =>
        match hit : OrderedMachine.array? e with
        | some (cost, obj) =>
          if ok : cost ≤ n+2 then
            return ⟨by
              simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt]
              rw [OrderedMachine.arrayDecl hit env .const x (n+6), show n+6-cost = n+2-cost+4 by omega]
              exact array _ _⟩
          else none
        | none => none
    else none
  | _ => none

/-- Check one successful pair at the reached state. Region commutation
supplies the opposite order, including the same heap and pending jobs. -/
private def arrays? (n : Nat) (s : State w) (a b : LinkedUnit) :
    Option (PLift (Machine.runUnits true (n+8) [a, b] s =
      Machine.runUnits true (n+8) [b, a] s)) := do
  let ⟨left⟩ ← arrayLocal? w n b.id a
  let ⟨right⟩ ← arrayLocal? w n a.id b
  if diff : a.id ≠ b.id then
    match first : CoreJS.inRegion a.id (Machine.execStmt true (n+8) a.env a.stmt) s with
    | .ok x t =>
      match second : CoreJS.inRegion b.id (Machine.execStmt true (n+8) b.env b.stmt) t with
      | .ok y u =>
        return ⟨by
          obtain ⟨v, first', second'⟩ :=
            local_inRegion_commute diff left right (fun _ h => h) (fun _ h => h) s t u x y first second
          obtain ⟨_, _, _⟩ := a
          obtain ⟨_, _, _⟩ := b
          simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt] at first second first' second'
          simp only [Machine.runUnits, M.bind_apply, first, second, first', second']⟩
      | _ => none
    | _ => none
  else none

/-- At the reached state even the region reset must be a no-op. -/
private def skipUndefined? (n : Nat) (s : State w) (u : LinkedUnit) :
    Option (PLift (Machine.runUnits true (n+8) [u] s = .ok () s)) := do
  let .decl .var _ .undef := u.stmt | none
  let x ← effect? n s u
  if ok : s.region = 0 ∧ x.value = .undef ∧ s.cellAt x.cell = some ⟨some .undef, true⟩ then
    return ⟨by
      have step := x.step s (.refl _ _) rfl
      rw [ok.2.1, ExactProjectedSwap.assign_same ok.2.2 (value := .undef) rfl] at step
      have reset : {s with region := 0} = s := by rw [← ok.1]
      rw [reset] at step
      obtain ⟨id, stmt, env⟩ := u
      simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at step
      simp only [Machine.runUnits, M.bind_apply, step]
      rfl⟩
  else none

/-- Run the call once. The second identity check uses its actual returned state,
including any queued continuation. The layout proof checks isolation separately. -/
private def skipAcrossCall? (n : Nat) (s : State w) (a b : LinkedUnit) :
    Option (PLift (Machine.runUnits true (n+8) [a, b] s =
      Machine.runUnits true (n+8) [b, a] s)) := do
  let .decl _ _ (.call (.var _) _) := b.stmt | none
  let ⟨before⟩ ← skipUndefined? n s a
  match ran : Machine.runUnits true (n+8) [b] s with
  | .ok () t =>
    let ⟨after⟩ ← skipUndefined? n t a
    return ⟨by
      change Machine.runUnits true (n+8) ([a] ++ [b]) s = Machine.runUnits true (n+8) ([b] ++ [a]) s
      rw [append, append]
      simp only [M.bind_apply, before, ran, after]⟩
  | _ => none

/-- Only the two exchanged units have to be total. The surrounding
schedule can suspend, throw, stop or leave work in the FIFO. -/
theorem commute {a b : LinkedUnit} (x : Write a) (y : Write b) (different : x.cell ≠ y.cell)
    (pre tail : List LinkedUnit) (n : Nat) :
    (Machine.runUnits true (n+8) (pre ++ a :: b :: tail) : M w Unit) =
      Machine.runUnits true (n+8) (pre ++ b :: a :: tail) := by
  rw [append, append]
  apply M.bind_congr rfl
  intro _
  funext s
  change Machine.runUnits true (n+8) ([a, b] ++ tail) s =
    Machine.runUnits true (n+8) ([b, a] ++ tail) s
  have same := commuteIndependent (x.effect n s) (y.effect n s)
    ⟨different, by simp [Write.effect], by simp [Write.effect]⟩
  simp only [append, M.bind_apply, same]

abbrev EqualRuns (us vs : List LinkedUnit) :=
  ∀ (w : World) n, (Machine.runUnits true (n+8) us : M w Unit) = Machine.runUnits true (n+8) vs

/-- A literal exchange needs no execution of the prefix, even when
the caller only wants equality at a particular state and bound. -/
private def literalStep? (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (EqualRuns (pre ++ a :: b :: tail) (pre ++ b :: a :: tail))) := do
  let x ← write? a
  let y ← write? b
  if different : x.cell ≠ y.cell then
    return ⟨fun _ n => commute x y different pre tail n⟩
  else none

/-- Replay the same adjacent exchanges whether we observe the whole
machine function or its result at one state and bound. After the last
swap, check the actual target's captures and scope compatibility. -/
private def replay.{u} {α : Type u} (observe : List LinkedUnit → α)
    (project : ∀ {us vs}, EqualRuns us vs → observe us = observe vs)
    (step : ∀ (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit),
      Option (PLift (observe (pre ++ a :: b :: tail) = observe (pre ++ b :: a :: tail))))
    (us vs : List LinkedUnit) (script : List Nat) : Option (PLift (observe us = observe vs)) :=
  go us script
where
  go (current : List LinkedUnit) : List Nat → Option (PLift (observe current = observe vs))
    | [] => do
      let ⟨same⟩ ← sameUnits? current vs
      if ok : OrderedMachine.compatible current vs then
        return ⟨project (fun _ n => OrderedMachine.run_same same ok n)⟩
      else none
    | index :: rest => do
      match split : current.drop index with
      | a :: b :: tail =>
        let pre := current.take index
        let ⟨swap⟩ ← step pre a b tail
        let ⟨more⟩ ← go (pre ++ b :: a :: tail) rest
        return ⟨by
          have cut := List.take_append_drop index current
          rw [split] at cut
          exact (congrArg observe cut.symm).trans (swap.trans more)⟩
      | _ => none

/-- Conditional exchanges use the state reached by the current prefix.
Supplied rows, even an empty table, require the footprint proof at every
crossing and disable the literal, array and call shortcuts. -/
private def reachedStep? (rows : Option UnitSummaries) (n : Nat) (initial : State w)
    (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (Machine.runUnits true (n+8) (pre ++ a :: b :: tail) initial =
      Machine.runUnits true (n+8) (pre ++ b :: a :: tail) initial)) := do
  if rows.isNone then
    if let some ⟨same⟩ := literalStep? pre a b tail then
      return ⟨congrFun (same w n) initial⟩
  match ran : Machine.runUnits true (n+8) pre initial with
  | .ok () reached =>
    let ⟨pair⟩ ← independent? rows a b n reached <|> (do
      guard rows.isNone
      arrays? n reached a b <|> skipAcrossCall? n reached a b <|>
        (skipAcrossCall? n reached b a).map fun ⟨swap⟩ => ⟨swap.symm⟩)
    return ⟨by
      change Machine.runUnits true (n+8) (pre ++ ([a, b] ++ tail)) initial =
        Machine.runUnits true (n+8) (pre ++ ([b, a] ++ tail)) initial
      rw [append, append (n+8) pre ([b, a] ++ tail)]
      simp only [M.bind_apply, ran, append (n+8) [a, b] tail,
        append (n+8) [b, a] tail, pair]⟩
  | _ => none

private def schedule? (rows : Option UnitSummaries) (us vs : List LinkedUnit) (n : Nat) (initial : State w)
    (plan : Option (List Nat) := ExactProjectedSwap.scriptFor us vs) :
    Option (PLift (Machine.runUnits true (n+8) us initial =
      Machine.runUnits true (n+8) vs initial)) := do
  replay (fun units => Machine.runUnits true (n+8) units initial)
    (fun same => congrFun (same w n) initial) (reachedStep? rows n initial) us vs (← plan)

/-- Check every crossing against the supplied rows, indexed by source
unit id. Even a literal pair must pass the summary and conflict checks.
Unchanged units are not certified. The result is equality of the complete
machine executions at this initial state and bound. -/
def checkFootprintSchedule? (rows : UnitSummaries) (us vs : List LinkedUnit)
    (n : Nat) (initial : State w) :=
  schedule? (some rows) us vs n initial

/-- Infer summaries for reached lexical exchanges within a common scope.
Retain the universal literal fast path and concrete cross-scope/call proofs. -/
def checkSchedule? (us vs : List LinkedUnit) (n : Nat) (initial : State w)
    (plan : Option (List Nat) := ExactProjectedSwap.scriptFor us vs) :=
  schedule? none us vs n initial plan

/-- Backward-compatible name for a reached-state schedule check. -/
def checkReached? (us vs : List LinkedUnit) (n : Nat) (initial : State w) :=
  checkSchedule? us vs n initial

/-- Universal literal exchange script, checked against final captures and
suffix scopes. Conditional reads use `checkSchedule?` instead. -/
def checkStatic? (us vs : List LinkedUnit) (plan : Option (List Nat) := ExactProjectedSwap.scriptFor us vs) :
    Option (PLift (EqualRuns us vs)) := do
  let run := fun (units : List LinkedUnit) (w : World) (n : Nat) =>
    (Machine.runUnits true (n+8) units : M w Unit)
  let ⟨same⟩ ← replay run (fun h => funext fun w => funext (h w))
    (fun pre a b tail => do
      let ⟨step⟩ ← literalStep? pre a b tail
      return ⟨funext fun w => funext (step w)⟩) us vs (← plan)
  return ⟨fun w n => congrFun (congrFun same w) n⟩

/-- Backward-compatible name for the universal literal checker. -/
def check? (us vs : List LinkedUnit) : Option (PLift (EqualRuns us vs)) :=
  checkStatic? us vs

end EsmSplit.Approaches.Operations.MachineExchange

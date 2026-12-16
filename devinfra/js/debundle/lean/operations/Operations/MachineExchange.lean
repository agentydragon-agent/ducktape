module

public import Operations.EffectBridge
public import Operations.MachineConstruction
public import Operations.MachineDeclaration
public import Operations.MachineDenseSpread
public import Operations.MachineProjection
public import Operations.MachineLocalCall
public import Operations.MachineRegion
public import Operations.MachineSchedule
public import Operations.MachineUniform
public import Operations.MachineWriter
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.CellFootprint
public import EsmSplit.CoreJS.ExchangeScript
public import EsmSplit.CoreJS.UnitMatch

public section

namespace EsmSplit.Approaches.Operations.MachineExchange

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine

variable {w : World}

variable {P : (w : World) → State w → Prop}

open MachineWriter (writeLive)

/-- GetBindingValue (#sec-declarative-environment-records-getbindingvalue-n-s)
needs an initialized binding. Only a var destination requires mutability. -/
abbrev LiveUnder (P : (w : World) → State w → Prop) (c : Addr) (mutable : Bool) :=
  ∀ {w : World} {s : State w}, P w s → ∃ v, s.cellAt c = some ⟨some v, mutable⟩

abbrev Lookup (P : (w : World) → State w → Prop) :=
  (c : Addr) → Option {mutable // LiveUnder P c mutable}

/-- An initializer's value is determined at the reached state. A copied
object reference must originate in one of its declared reads. -/
structure Source (P : (w : World) → State w → Prop) where
  reads : List Addr
  get? : (Addr → Option Binding) → Option Val
  known : ∀ {w : World} {s : State w}, P w s → (get? s.cellAt).isSome
  escape : ∀ {w : World} {s : State w} a, get? s.cellAt = some (.obj a) →
    ∃ src ∈ reads, (s.cellAt src).bind Binding.value = some (.obj a)

def Source.value (x : Source P) (s : State w) (reached : P w s) : Val :=
  (x.get? s.cellAt).get (x.known reached)

structure Write (P : (w : World) → State w → Prop) (u : LinkedUnit) (cost : Nat) extends Source P where
  cell : Addr
  run : ∀ {w : World} {s : State w} (reached : P w s) n (t : State w),
    CellsAgree (· ∈ cell :: reads) t s →
    CoreJS.inRegion u.id (Machine.execStmt (n+2) u.env u.stmt) t =
      if n < cost + 1 then .fuel else .ok .normal {t.assign cell (toSource.value s reached) with region := 0}

private theorem literalPrimitive {e : Expr} {v : Val} (lit : e.literalValue? = some v) :
    ∀ obj, v ≠ .obj obj := by
  cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;>
    subst v <;> simp

structure Atom (P : (w : World) → State w → Prop) (env : Env) (e : Expr) (cost : Nat) extends Source P where
  read : ∀ {w : World} {s : State w} (reached : P w s) (t : State w),
    CellsAgree (· ∈ reads) t s → MachineProjection.Reads t env e cost (toSource.value s reached)

/-- GetValue (#sec-getvalue) for a resolved name observes the actual
binding after the prefix, even when the prefix reassigned it. -/
def atom? (lookup : Lookup P) (env : Env) : (e : Expr) → Option (Atom P env e 1)
  | .var name => do
    let some src := (env.vars.lookup name).attach | none
    let ⟨mutable, live⟩ ← lookup src.val
    return ⟨⟨[src.val], fun cell => (cell src.val).bind Binding.value, by
        intro w s reached
        obtain ⟨v, cell⟩ := live reached
        simp [cell], fun _ h => ⟨src.val, by simp, h⟩⟩, by
      intro w s reached t agree
      obtain ⟨v, cell⟩ := live reached
      apply MachineProjection.Reads.named
      simp [readVar, src.property, M.bind_apply, getState,
        (agree src.val (by simp)).trans cell, Source.value, cell]
      rfl⟩
  | e =>
    match lit : e.literalValue? with
    | some v => some ⟨⟨[], fun _ => some v, fun _ => rfl, fun a h => (literalPrimitive lit a (Option.some.inj h)).elim⟩,
        fun _ _ _ => MachineProjection.Reads.literal lit⟩
    | none => none

/-- ArrayAccumulation for ordinary one-tick reads. An element may be
a reference to any live value, provided the peer cannot write its cell. -/
def arrayReads? (lookup : Lookup P) (peer : Nat) (env : Env) :
    (es : List Expr) → Option (PLift (∀ {w : World} {s : State w}, P w s →
      ∀ t : State w, (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
        ∃ vs, OrderedMachine.Arguments t env es vs))
  | [] => some ⟨by intros; exact ⟨[], OrderedMachine.Arguments.nil⟩⟩
  | e :: es => do
    let atom ← atom? lookup env e
    if valid : e.argument.1 = false ∧ ∀ c ∈ atom.reads, c.region ≠ peer+1 then
      let ⟨rest⟩ ← arrayReads? lookup peer env es
      return ⟨by
        intro w s reached t agree
        obtain ⟨vs, tail⟩ := rest reached t agree
        have read := atom.read reached t fun c mem => agree c (valid.2 c mem)
        refine ⟨atom.value s reached :: vs, OrderedMachine.Arguments.cons ?_ tail⟩
        intro k n
        change ((Next.over k <$> guarded (enter (hooks w (n+2)) (.args env (e :: es)))) >>=
          Machine.run (n+2)) t = _
        have plain := valid.1
        have arg : e.argument = (false, e) := by cases e <;> first | rfl | contradiction
        rw [Machine.enter, arg]
        change Machine.run (n+2) (.expr env e, .argHead env false es :: k) t = _
        rw [read _ (n+1)]
        rfl⟩
    else none

private def declare? {cost id : Nat} {kind : DeclKind} {env : Env} {x : Name} {e : Expr}
    (lookup : Lookup P) (rhs : Atom P env e cost) :
    Option {write : Write P (id, .decl kind x e, env) cost // env.vars.lookup x = some write.cell} := do
    let some dest := (env.vars.lookup x).attach | none
    let ⟨live⟩ ← (show Option (PLift (kind = .var → LiveUnder P dest.val true)) from
      if h : kind = .var then do
        let ⟨true, ok⟩ ← lookup dest.val | none
        return ⟨fun _ => ok⟩
      else some ⟨fun isVar => (h isVar).elim⟩)
    return ⟨⟨rhs.toSource, dest.val, by
      intro w s reached n t agree
      let active := {t with region := id+1}
      let v := rhs.value s reached
      have write : (if kind == .var then writeVar env x v else initVar env x v) active =
          .ok () (active.assign dest.val v) := by
        by_cases h : kind = .var
        · obtain ⟨old, ok⟩ := live h reached
          have ready : active.cellAt dest.val = some ⟨some old, true⟩ :=
            (agree dest.val (by simp)).trans ok
          rw [ite_eq_left (by simp [h])]
          exact writeLive dest.property ready v
        · simp only [beq_iff_eq, h, ↓reduceIte, initVar, dest.property]
          rfl
      have read := rhs.read reached active fun c mem => agree c (List.mem_cons_of_mem _ mem)
      have done := MachineDeclaration.complete read write (n+2)
      simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, inRegion_result]
      rw [done]
      by_cases h : n < cost + 1
      · rw [ite_eq_left h, ite_eq_left (by omega)]
      · rw [ite_eq_right h, ite_eq_right (by omega)] <;> rfl⟩, dest.property⟩

def write? (lookup : Lookup P) : (u : LinkedUnit) → Option (Write P u 1)
  | (_, .decl _ _ e, env) => do
    let atom ← atom? lookup env e
    return (← declare? lookup atom).val
  | _ => none

/-- Region ownership is only needed to cross an allocation. Independent
writes can still exchange by cell when the destination belongs elsewhere. -/
def memberWrite? (ps : List HostPromise) (admit : ∀ {w s}, P w s → HostPromise.Worlds ps w)
    (lookup : Lookup P) : (u : LinkedUnit) → Option {write : Write P u 7 //
      write.cell.region = u.id+1 → ∀ w, HostPromise.Worlds ps w → ∀ peer, MachineUniform.Confined w peer u}
  | (id, .decl kind x e, env) => do
    let ⟨value, read⟩ ← MachineProjection.stableMember? ps e
    let rhs : Atom P env e 7 := ⟨⟨[], fun _ => some value.val, fun _ => rfl, by
      intro w s a h
      cases value <;> simp [HostValue.val] at h⟩, fun reached t _ => read (admit reached) t env⟩
    let ⟨write, linked⟩ ← declare? (id := id) (kind := kind) (x := x) lookup rhs
    return ⟨write, fun own _ hw _ => MachineUniform.confinedRead linked own (fun t => read hw t env)⟩
  | _ => none

/-- A peer may change only its own region. The reached value and the
writability of the destination are therefore sufficient at every cost. -/
def Write.available? {cost : Nat} {u : LinkedUnit} (write : Write P u cost) (peer : Nat) :
    Option (PLift (∀ {w : World} {s : State w}, P w s → MachineUniform.Available u peer s)) := do
  if away : ∀ c ∈ write.cell :: write.reads, c.region ≠ peer+1 then
    return ⟨by
      intro w t reached m v agree _
      unfold MachineUniform.action
      rw [write.run reached m v (fun c mem => agree c (away c mem))]
      split
      · exact .inl rfl
      · exact .inr ⟨_, rfl⟩⟩
  else none

private def unconditional : Lookup (fun _ _ => True) := fun _ => none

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
    inRegion u.id (Machine.execStmt n u.env u.stmt) t =
      .ok .normal {t.assign cell value with region := 0}

variable {a b : LinkedUnit} {n : Nat} {s : State w}

/-- A successful [PutValue](https://tc39.es/ecma262/#sec-putvalue) whose only
dependency and only effect is the live target binding. -/
structure BindingWrite (u : LinkedUnit) (n : Nat) (s : State w) where
  cell : Addr
  value : Val
  step : ∀ t : State w, t.cellAt cell = s.cellAt cell →
    inRegion u.id (Machine.execStmt (n+8) u.env u.stmt) t =
      .ok .normal {t.assign cell value with region := 0}

/-- A region-local allocation can capture the written cell but must
neither read it nor replace its row. -/
theorem localIndependent {c : Addr} (away : c.region ≠ b.id+1)
    (localStep : Local (b.id+1) (fun a => a.region ≠ c.region)
      (Machine.execStmt (n+8) b.env b.stmt : M w Flow))
    {f t} (ran : inRegion b.id (Machine.execStmt (n+8) b.env b.stmt) s = .ok f t) :
    MachineWriter.Independent c {s with region := b.id+1} n b.env b.stmt := by
  obtain ⟨u, ok, rfl⟩ := inRegion_ok_state ran
  intro v
  let active := {s with region := b.id+1}
  have sees : Sees (b.id+1) (fun a => a.region ≠ c.region) active (active.assign c v) := by
    refine ⟨rfl, rfl, rfl, ?_, fun a ha => (State.cellAt_assign_other active _ _ a (fun h => ha (h ▸ rfl))).symm⟩
    simp only [State.assign, Array.getElem?_modify, away, ↓reduceIte]
  obtain ⟨H, C, rfl, moved⟩ := localStep _ _ _ _ sees ok
  refine ⟨_, _, ok, ?_, ?_⟩
  · simp only [State.cellAt_put, away, ↓reduceIte, active]
  · rw [State.assign_put _ _ _ away]
    exact moved

/-- A peer preserving the binding and commuting with its assignment
permits the same exchange for a simple write or a read-modify-write. -/
theorem commuteBinding (x : BindingWrite a n s)
    (free : MachineWriter.Independent x.cell {s with region := b.id+1} n b.env b.stmt) :
    Machine.runUnits (n+8) [a,b] s = Machine.runUnits (n+8) [b,a] s := by
  obtain ⟨_, t, before, kept, after⟩ := free x.value
  have one := x.step s rfl
  have two := inRegion_of (s := s) (id := b.id) before
  have left := inRegion_of (s := {s.assign x.cell x.value with region := 0}) (id := b.id) after
  have right := x.step {t with region := 0} kept
  obtain ⟨_, _, _⟩ := a
  obtain ⟨_, _, _⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt] at one two left right
  simp only [Machine.runUnits, M.bind_apply, one, two, left, right]
  rfl

private theorem put {env : Env} {x : Name} {c : Addr} {old : Val} (linked : env.vars.lookup x = some c)
    (live : s.cellAt c = some ⟨some old, true⟩) (v : Val) (n : Nat) :
    (Machine.run (n+3) (.ret (.val v), [.assignPut env (.name x), .exprStmt]) >>= Ret.flow?) s =
      .ok .normal (s.assign c v) := by
  rw [M.bind_apply, MachineWriter.put linked live v [.exprStmt] (n+2)]
  rfl

private theorem assign {env : Env} {x : Name} {c : Addr} {old : Val} {rhs : Expr} {v : Val}
    (linked : env.vars.lookup x = some c) (live : s.cellAt c = some ⟨some old, true⟩)
    (lit : rhs.literalValue? = some v) (n : Nat) :
    Machine.execStmt (n+8) env (.expr (.assign (.var x) rhs)) s =
      .ok .normal (s.assign c v) := by
  cases rhs <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;>
    subst lit <;> exact put linked live _ n

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
on two primitive strings has no conversion hooks. The read must see the
same live binding that the assignment updates. -/
private theorem appendString {env : Env} {x : Name} {c : Addr} {a : String}
    (linked : env.vars.lookup x = some c) (live : s.cellAt c = some ⟨some (.str (.text a)), true⟩)
    (b : String) (n : Nat) :
    Machine.execStmt (n+8) env (.expr (.assignOp (.var x) .add (.str (.text b)))) s =
      .ok .normal (s.assign c (.str (.text (a ++ b)))) := by
  have read : readVar env x s = .ok (.str (.text a)) s := by
    simp only [readVar, linked, M.bind_apply, getState, live]
    rfl
  let next (old : Val) : Next :=
    (.expr env (.str (.text b)), [.assignOpRhs env (.name x) .add old])
  change ((Next.over [.exprStmt] <$> guarded (readVar env x >>= fun old => pure (next old))) >>=
    Machine.run (n+4) >>= Ret.flow?) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, read]
  have done := put linked live (.str (.text (a ++ b))) n
  simp only [M.bind_apply] at done
  exact done

private def bindingWrite? (s : State w) : (n : Nat) → (u : LinkedUnit) → Option (BindingWrite u n s)
  | n, (id, .decl .var x e, env) => do
    match linked : env.vars.lookup x, lit : e.literalValue? with
    | some c, some v =>
      match live : s.cellAt c with
      | some ⟨some old, true⟩ =>
        return ⟨c, v, by
          intro t same
          have active : ({t with region := id+1} : State w).cellAt c = some ⟨some old, true⟩ := same.trans live
          simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, OrderedMachine.literal lit,
            SharedPrefix.finish env .var x v (n+3), BEq.rfl, ↓reduceIte, CoreJS.inRegion, modifyState,
            M.bind_apply, writeLive linked active]
          rfl⟩
      | _ => none
    | _, _ => none
  | n, (id, .expr (.assignOp (.var x) .add (.str (.text b))), env) => do
    match linked : env.vars.lookup x with
    | some c =>
      match live : s.cellAt c with
      | some ⟨some (.str (.text a)), true⟩ =>
        return ⟨c, .str (.text (a ++ b)), fun t same =>
          inRegion_of (id := id) (s := t)
            (u := ({t with region := id+1} : State w).assign c (.str (.text (a ++ b))))
            (appendString (s := {t with region := id+1}) linked (same.trans live) b n)⟩
      | _ => none
    | none => none
  | n+3, (id, .ite (.bool true) (.expr (.assign (.var x) e)) _, env) => do
    match linked : env.vars.lookup x, lit : e.literalValue? with
    | some c, some v =>
      match live : s.cellAt c with
      | some ⟨some old, true⟩ =>
        return ⟨c, v, by
          intro t same
          exact inRegion_of (id := id) (s := t)
            (u := ({t with region := id+1} : State w).assign c v)
            (assign (s := {t with region := id+1}) linked (same.trans live) lit n)⟩
      | _ => none
    | _, _ => none
  | n, u => do
    let x ← write? unconditional u
    if empty : x.reads = [] then
      return ⟨x.cell, x.value s trivial, fun t same => by
        have agree : CellsAgree (· ∈ x.cell :: x.reads) t s := by
          intro a mem
          simp only [empty, List.mem_singleton] at mem
          exact mem.symm ▸ same
        rw [x.run trivial (n+6) t agree, ite_eq_right (by omega)]⟩
    else none

private def bindingPair? (n : Nat) (s : State w) (a b : LinkedUnit) :
    Option (PLift (Machine.runUnits (n+8) [a, b] s =
      Machine.runUnits (n+8) [b, a] s)) := do
  let x ← bindingWrite? s n a
  if let some ⟨free⟩ := MachineWriter.check? x.cell {s with region := b.id+1} n b.env b.stmt then
    return ⟨commuteBinding x free⟩
  if ok : x.cell.region ≠ b.id+1 ∧ x.cell.region ≠ 0 then
    let ⟨peer⟩ ← MachineRegion.local? w n (x.cell.region-1) b
    match ran : inRegion b.id (Machine.execStmt (n+8) b.env b.stmt) s with
    | .ok _ _ => return ⟨by
      rw [show x.cell.region-1+1 = x.cell.region by omega] at peer
      exact commuteBinding x (localIndependent ok.1 peer ran)⟩
    | _ => none
  else none

/-- Read/read sharing is harmless, including two aliases of one object. -/
abbrev Independent (x : LocalEffect a n s) (y : LocalEffect b n s) : Prop :=
  x.cell ≠ y.cell ∧ y.cell ∉ x.reads ∧ x.cell ∉ y.reads

theorem commuteIndependent (x : LocalEffect a n s) (y : LocalEffect b n s)
    (safe : Independent x y) :
    Machine.runUnits n [a, b] s = Machine.runUnits n [b, a] s := by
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

def Write.effect {i : Nat} (x : Write P a i) (n : Nat) (reached : P w s) (enough : ¬n < i+1) :
    LocalEffect a (n+2) s :=
  ⟨x.cell :: x.reads, x.cell, x.value s reached, by
    intro addr h
    obtain ⟨src, mem, found⟩ := x.escape (s := s) addr (by rw [← h]; exact (Option.some_get _).symm)
    exact ⟨src, List.mem_cons_of_mem _ mem, found⟩, fun t agree _ => by
      rw [x.run reached n t agree, ite_eq_right enough]⟩

/-- Replaying a declaration's RHS reaches its binding operation with the
same value and store. Only an identifier may copy a heap reference. -/
structure Initializer (n : Nat) (s : State w) (env : Env) (kind : DeclKind) (x : Name) (e : Expr) where
  cells : List Addr
  value : Val
  escape : ∀ a, value = .obj a →
    ∃ src ∈ cells, (s.cellAt src).bind Binding.value = some (.obj a)
  replay : ∀ t : State w, CellsAgree (· ∈ cells) t s → t.heap = s.heap →
    Machine.execStmt (n+8) env (.decl kind x e) t =
      ((if kind == .var then writeVar env x value else initVar env x value) >>= fun _ => pure .normal) t

private def initializer? (contract : MachineProjection.Contract w) (n : Nat) (s : State w)
    (env : Env) (x : Name) (dest : Addr) :
    (kind : DeclKind) → (e : Expr) → Option (Initializer n s env kind x e)
  | .const, .call (.var f) [] => do
    match linked : env.vars.lookup f with
    | some src =>
      guard (dest != src)
      match cell : s.cellAt src with
      | some ⟨some (.obj a), _⟩ =>
        match found : s.objAt a with
        | some o =>
          match plain : o.proxy, code : o.code with
          | none, some (.closure (.mk _ .normal _ [] [.ret (.num value)] _) _ []) =>
            if enough : 8 ≤ n then
              return ⟨[src], .num value, by simp, by
                intro t agree heap
                have obj : t.objAt a = some o := by
                  simp only [State.objAt, heap]
                  exact found
                have call := SharedPrefix.constantInitializer linked
                  ((agree src (by simp)).trans cell) obj plain code x (n-8)
                rw [show n-8+16 = n+8 by omega] at call
                exact call⟩
            else none
          | _, _ => none
        | none => none
      | _ => none
    | none => none
  | kind, .var source => do
    match linked : env.vars.lookup source with
    | some src =>
      match cell : s.cellAt src with
      | some ⟨some v, _⟩ =>
        return ⟨[src], v, fun a eq => ⟨src, by simp, by simp [cell, eq]⟩, by
          intro t agree _
          apply SharedPrefix.aliasInitializer (f := source)
          simp only [readVar, linked, M.bind_apply, getState, (agree src (by simp)).trans cell]
          rfl⟩
      | _ => none
    | none => none
  | kind, e => do
    let p ← MachineProjection.scalar? s env e <|> MachineProjection.project contract s env e
    if ok : p.cost ≤ n+4 ∧ (p.value matches .obj _) = false then
      return ⟨p.cells, p.value, fun a eq => by have := ok.2; simp [eq] at this, by
        intro t agree heap
        have projected := (p.replay t agree heap).declaration kind x (n+4-p.cost)
        rw [show n+4-p.cost+3+p.cost+1 = n+8 by omega] at projected
        exact projected⟩
    else none

/-- BindingInitialization (#sec-runtime-semantics-bindinginitialization)
uses the linked slot directly. PutValue (#sec-putvalue) for a hoisted var
also observes the target's initialization and mutability. -/
def Initializer.effect? {env : Env} {kind : DeclKind} {x : Name} {e : Expr}
    (rhs : Initializer n s env kind x e) (id : Nat) {dest : Addr}
    (linked : env.vars.lookup x = some dest) :
    Option (LocalEffect (id, .decl kind x e, env) (n+8) s) := do
  let reads := if kind == .var then dest :: rhs.cells else rhs.cells
  let ⟨live⟩ ← (show Option (PLift (kind = .var → ∃ old, s.cellAt dest = some ⟨some old, true⟩)) from
    if var : kind = .var then
      match s.cellAt dest with
      | some ⟨some old, true⟩ => some ⟨fun _ => ⟨old, rfl⟩⟩
      | _ => none
    else some ⟨fun h => (var h).elim⟩)
  have included : ∀ c, c ∈ rhs.cells → c ∈ reads := by
    intro c mem
    unfold reads
    split <;> simp [mem]
  return ⟨reads, dest, rhs.value, by
    intro a eq
    obtain ⟨src, mem, found⟩ := rhs.escape a eq
    exact ⟨src, included src mem, found⟩, by
    intro t agree heap
    let u := {t with region := id + 1}
    have keep : CellsAgree (· ∈ rhs.cells) u s := fun c h => agree c (included c h)
    have evaluated := rhs.replay u keep heap
    simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, CoreJS.inRegion, M.bind_apply, modifyState]
    erw [evaluated]
    cases kind with
    | var =>
      obtain ⟨old, active⟩ := live rfl
      have writable : u.cellAt dest = some ⟨some old, true⟩ :=
        (agree dest (by simp [reads])).trans active
      simp only [BEq.rfl, ↓reduceIte, M.bind_apply, writeLive linked writable rhs.value]
      rfl
    | let_ | «const» =>
      simp only [initVar, linked]
      rfl⟩

def effect? (n : Nat) (s : State w) (u : LinkedUnit) (contract : MachineProjection.Contract w := .empty) :
    Option (LocalEffect u (n+8) s) :=
  match u with
  | (id, .decl kind x e, env) => do
    match linked : env.vars.lookup x with
    | some dest =>
      let rhs ← initializer? contract n s env x dest kind e
      rhs.effect? id linked
    | none => none
  | _ => none

/-- Lift the structural non-conflict rule to the suspending machine.
The two LocalEffects supply the actual step at the reached state. -/
theorem commuteFootprints (B : UnitSummaries) (i j : Nat)
    (x : LocalEffect a (n+8) s) (y : LocalEffect b (n+8) s)
    (left : EffectBridge.Covers B i a x.cell x.reads)
    (right : EffectBridge.Covers B j b y.cell y.reads)
    (linked : EffectBridge.Resolves a.env (B.stmt i) b.env (B.stmt j))
    (clear : B.conflict i j = false) :
    Machine.runUnits (n+8) [a, b] s = Machine.runUnits (n+8) [b, a] s :=
  commuteIndependent x y (EffectBridge.separate left right linked clear)

private def checkRows? (B : UnitSummaries) (i j : Nat)
    (x : LocalEffect a (n+8) s) (y : LocalEffect b (n+8) s) :
    Option (PLift (Machine.runUnits (n+8) [a, b] s =
      Machine.runUnits (n+8) [b, a] s)) := do
  let ⟨safe⟩ ← EffectBridge.check? B i j a b x.cell y.cell x.reads y.reads
  return ⟨commuteIndependent x y safe⟩

private def independent? (contract : MachineProjection.Contract w) (rows : Option UnitSummaries) (a b : LinkedUnit) (n : Nat) (s : State w) :
    Option (PLift (Machine.runUnits (n+8) [a, b] s =
      Machine.runUnits (n+8) [b, a] s)) := do
  let x ← effect? n s a contract
  let y ← effect? n s b contract
  if let some B := rows then
    checkRows? B a.id b.id x y
  else
    if a.env.vars == b.env.vars then
      if let (some left, some right) := (EffectBridge.derive? a.stmt, EffectBridge.derive? b.stmt) then
        return ← checkRows? [left, right] 0 1 x y
    if safe : Independent x y then return ⟨commuteIndependent x y safe⟩ else none

/-- Check one successful pair at the reached state. Region commutation
supplies the opposite order, including the same heap and pending jobs. -/
private def regions? (contract : MachineProjection.Contract w) (n : Nat) (s : State w) (a b : LinkedUnit) :
    Option (PLift (Machine.runUnits (n+8) [a, b] s =
      Machine.runUnits (n+8) [b, a] s)) := do
  let reduce (peer : Nat) (u : LinkedUnit) : Option (MachineReduction.Reduction peer s n u) :=
    match MachineRegion.local? w n peer u <|> MachineLocalCall.local? w n peer u with
    | some ⟨frame⟩ => some ⟨_, frame, fun _ _ => rfl⟩
    | none => MachineDenseSpread.reduce? peer s n u <|> do
      let ⟨read⟩ ← contract.constructorRead
      MachineConstruction.reduce? (read.readObservedRef_eq_pure (by decide)) s peer n u
  let left ← reduce b.id a
  let right ← reduce a.id b
  if diff : a.id ≠ b.id then
    match first : CoreJS.inRegion a.id left.action s with
    | .ok _ t =>
      match second : CoreJS.inRegion b.id right.action t with
      | .ok _ _ => return ⟨MachineReduction.commute left right diff first second⟩
      | _ => none
    | _ => none
  else none

/-- [PutValue](https://tc39.es/ecma262/#sec-putvalue) on a resolved mutable
binding already holding undefined. The region reset must be inert too. -/
def Redundant (c : Addr) (s : State w) : Prop :=
  s.region = 0 ∧ s.cellAt c = some ⟨some .undef, true⟩

private theorem reset {s : State w} {env : Env} {x : Name} {c : Addr}
    (linked : env.vars.lookup x = some c) (same : Redundant c s) (id n : Nat) :
    Machine.runUnits n [(id, .decl .var x .undef, env)] s =
      if n < 4 then .fuel else .ok () s := by
  let active := {s with region := id+1}
  have write := writeLive linked (show active.cellAt c = _ from same.2) .undef
  rw [State.assign_same (show active.cellAt c = _ from same.2) (value := .undef) rfl] at write
  have step := MachineDeclaration.complete (s := active) (t := active) (env := env) (x := x)
    (e := .undef) (kind := .var) (v := .undef) (cost := 1) (fun _ _ => rfl) write n
  have root : {active with region := 0} = s := by simp [active, ← same.1]
  simp only [Machine.runUnits, M.bind_apply, inRegion_result]
  rw [show ({s with region := id+1} : State w) = active from rfl, step]
  by_cases h : n < 4 <;> simp only [show 1+3 = 4 from rfl, h, ↓reduceIte]
  change Res.ok () {active with region := 0} = _
  rw [root]

/-- [VariableStatement](https://tc39.es/ecma262/#sec-variable-statement)
with an explicit undefined initializer can cross a block of calls. Only
normal returns need preserve the binding: throws skip the delayed reset.
The short-run premise excludes an abrupt completion before the reset's
fourth tick. All other effects, including queued jobs, are retained. -/
theorem swapReset {s : State w} {env : Env} {x : Name} {c : Addr} {calls : List LinkedUnit}
    (linked : env.vars.lookup x = some c) (before : Redundant c s)
    (short : Machine.runUnits 3 calls s = .fuel)
    (keep : ∀ n t, Machine.runUnits n calls s = .ok () t → Redundant c t)
    (id n : Nat) :
    Machine.runUnits n ([(id, .decl .var x .undef, env)] ++ calls) s =
      Machine.runUnits n (calls ++ [(id, .decl .var x .undef, env)]) s := by
  rw [append, append, M.bind_apply, M.bind_apply, reset linked before]
  by_cases h : n < 4
  · have low := Suspending.runUnits_le (show n ≤ 3 by omega) calls s
    rw [ite_eq_left h, low.elim (fun h => h) (fun eq => eq.trans short)]
  rw [ite_eq_right h]
  cases ran : Machine.runUnits n calls s with
  | ok v t =>
    cases v
    change Machine.runUnits n calls s = Machine.runUnits n [(id, .decl .var x .undef, env)] t
    rw [ran, reset linked (keep n t ran), ite_eq_right h]
  | _ => exact ran

/-- A completed run fixes every non-fuel result, in either direction
of the fuel order. Check the reached world and display only. -/
def checkReset? (bound : Nat) (s : State w) (calls : List LinkedUnit) :
    (pivot : LinkedUnit) → Option (PLift (∀ n, Machine.runUnits n ([pivot] ++ calls) s =
      Machine.runUnits n (calls ++ [pivot]) s))
  | (id, .decl .var x .undef, env) => do
    let some ⟨c, linked⟩ := (env.vars.lookup x).attach | none
    if before : s.region = 0 ∧ s.cellAt c = some ⟨some .undef, true⟩ then
      match short : Machine.runUnits 3 calls s with
      | .fuel =>
        have unique (n : Nat) (t : State w) (normal : Machine.runUnits n calls s = .ok () t)
            (done : Machine.runUnits bound calls s ≠ .fuel) : Machine.runUnits bound calls s = .ok () t := by
          rcases Nat.le_total bound n with le | le
          · exact ((Suspending.runUnits_le le calls s).resolve_left done).trans normal
          · have more := Suspending.runUnits_le le calls s
            rw [normal] at more
            exact (more.resolve_left (by intro h; cases h)).symm
        match ran : Machine.runUnits bound calls s with
        | .ok () t =>
          if after : t.region = 0 ∧ t.cellAt c = some ⟨some .undef, true⟩ then
            return ⟨swapReset linked before short (by
              intro n u ok
              have eq := (unique n u ok (by rw [ran]; intro h; cases h)).symm.trans ran
              cases eq
              exact after) id⟩
          else none
        | .throw _ _ =>
          return ⟨swapReset linked before short (by
            intro n u ok
            have eq := (unique n u ok (by rw [ran]; intro h; cases h)).symm.trans ran
            contradiction) id⟩
        | _ => none
      | _ => none
    else none
  | _ => none

private def skipAcrossCall? (n : Nat) (s : State w) (a b : LinkedUnit) :
    Option (PLift (Machine.runUnits (n+8) [a, b] s =
      Machine.runUnits (n+8) [b, a] s)) := do
  let .decl _ _ (.call (.var _) _) := b.stmt | none
  let ⟨same⟩ ← checkReset? (n+8) s [b] a
  return ⟨same (n+8)⟩

private theorem short {i j : Nat} (x : Write P a i) (y : Write P b j)
    (away : y.cell ∉ x.cell :: x.reads) (tail : List LinkedUnit)
    (reached : P w s) (small : n < i+1) :
    Machine.runUnits (n+2) (a :: b :: tail) s = Machine.runUnits (n+2) (b :: a :: tail) s := by
  have one := x.run reached n s (.refl _ _)
  have two := y.run reached n s (.refl _ _)
  have after := x.run reached n {s.assign y.cell (y.value s reached) with region := 0}
    (fun c mem => State.cellAt_assign_other s _ _ c (fun eq => away (eq ▸ mem)))
  obtain ⟨_, _, _⟩ := a
  obtain ⟨_, _, _⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, ite_eq_left small] at one two after
  by_cases h : n < j+1 <;> simp only [Machine.runUnits, M.bind_apply, one, two, after, h, ↓reduceIte]

/-- A successful prefix establishes the premise only once. If either
initializer is short of fuel, it also runs short after the peer's write. -/
theorem commute {i j : Nat} (x : Write P a i) (y : Write P b j)
    (safe : x.cell ≠ y.cell ∧ y.cell ∉ x.reads ∧ x.cell ∉ y.reads)
    (tail : List LinkedUnit) (n : Nat) (reached : P w s) :
    Machine.runUnits (n+2) (a :: b :: tail) s = Machine.runUnits (n+2) (b :: a :: tail) s := by
  by_cases left : n < i+1
  · exact short x y (by simp [Ne.symm safe.1, safe.2.1]) tail reached left
  by_cases right : n < j+1
  · exact (short y x (by simp [safe.1, safe.2.2]) tail reached right).symm
  change Machine.runUnits (n+2) ([a, b] ++ tail) s = Machine.runUnits (n+2) ([b, a] ++ tail) s
  have same := commuteIndependent (x.effect n reached left) (y.effect n reached right)
    ⟨safe.1, by simp [Write.effect, Ne.symm safe.1, safe.2.1], by simp [Write.effect, safe.1, safe.2.2]⟩
  simp only [append, M.bind_apply, same]

/-- Check the two writes without evaluating the prefix. Abrupt prefixes
never need any binding evidence. -/
def writeSwap? {i j : Nat}
    (pre : List LinkedUnit) {a b : LinkedUnit} (x : Write P a i) (y : Write P b j) (tail : List LinkedUnit) :
    Option (PLift (∀ (w : World) n (s : State w),
      (∀ t, Machine.runUnits (n+2) pre s = .ok () t → P w t) →
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) s =
        Machine.runUnits (n+2) (pre ++ b :: a :: tail) s)) := do
  if safe : x.cell ≠ y.cell ∧ y.cell ∉ x.reads ∧ x.cell ∉ y.reads then
    return ⟨by
      intro w n s post
      simp only [append, M.bind_apply]
      cases ran : Machine.runUnits (n+2) pre s with
      | ok _ t => exact commute x y safe tail n (post t ran)
      | _ => rfl⟩
  else none

def atomSwap? (lookup : Lookup P)
    (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (∀ (w : World) n (s : State w),
      (∀ t, Machine.runUnits (n+2) pre s = .ok () t → P w t) →
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) s =
        Machine.runUnits (n+2) (pre ++ b :: a :: tail) s)) := do
  let x ← write? lookup a
  let y ← write? lookup b
  writeSwap? pre x y tail

private def literalStep? (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (EqualRuns (pre ++ a :: b :: tail) (pre ++ b :: a :: tail))) := do
  let ⟨same⟩ ← atomSwap? unconditional pre a b tail
  return ⟨fun w n => funext fun s => same w n s fun _ _ => trivial⟩

/-- Replay the same adjacent exchanges whether we observe the whole
machine function or its result at one state and bound. After the last
swap, check the actual target's captures and scope compatibility. -/
def replay.{u} {α : Type u} (observe : List LinkedUnit → α)
    (project : ∀ {us vs}, EqualRuns us vs → observe us = observe vs)
    (us vs : List LinkedUnit)
    (step : ∀ (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit),
      Option (PLift (observe (pre ++ a :: b :: tail) = observe (pre ++ b :: a :: tail))))
    (script : List Nat) : Option (PLift (observe us = observe vs)) :=
  go us script
where
  go (current : List LinkedUnit) : List Nat → Option (PLift (observe current = observe vs))
    | [] => do
      let ⟨same⟩ ← (checkOrdered current vs).toOption
      return ⟨project same⟩
    | index :: rest => do
      let ⟨pre, a, b, tail, cut⟩ ← ExchangeScript.position? current index
      let ⟨swap⟩ ← step pre a b tail
      let ⟨more⟩ ← go (pre ++ b :: a :: tail) rest
      return ⟨(congrArg observe cut).trans (swap.trans more)⟩

/-- Conditional exchanges use the state reached by the current prefix.
Supplied rows, even an empty table, require the footprint proof at every
crossing and disable the literal, array and call shortcuts. -/
private def reachedStep? (contract : MachineProjection.Contract w) (rows : Option UnitSummaries) (n : Nat) (initial : State w)
    (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (Machine.runUnits (n+8) (pre ++ a :: b :: tail) initial =
      Machine.runUnits (n+8) (pre ++ b :: a :: tail) initial)) := do
  if rows.isNone then
    if let some ⟨same⟩ := literalStep? pre a b tail then
      return ⟨congrFun (same w (n+6)) initial⟩
  match ran : Machine.runUnits (n+8) pre initial with
  | .ok () reached =>
    let ⟨pair⟩ ← independent? contract rows a b n reached <|> (do
      guard rows.isNone
      regions? contract n reached a b <|> bindingPair? n reached a b <|>
        ((bindingPair? n reached b a).map fun ⟨swap⟩ => ⟨swap.symm⟩) <|>
        skipAcrossCall? n reached a b <|>
        (skipAcrossCall? n reached b a).map fun ⟨swap⟩ => ⟨swap.symm⟩)
    return ⟨by
      change Machine.runUnits (n+8) (pre ++ ([a, b] ++ tail)) initial =
        Machine.runUnits (n+8) (pre ++ ([b, a] ++ tail)) initial
      rw [append, append (n+8) pre ([b, a] ++ tail)]
      simp only [M.bind_apply, ran, append (n+8) [a, b] tail,
        append (n+8) [b, a] tail, pair]⟩
  | _ => none

private def schedule? (contract : MachineProjection.Contract w) (rows : Option UnitSummaries) (us vs : List LinkedUnit) (n : Nat) (initial : State w)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (Machine.runUnits (n+8) us initial =
      Machine.runUnits (n+8) vs initial)) := do
  replay (fun units => Machine.runUnits (n+8) units initial)
    (fun same => congrFun (same w (n+6)) initial) us vs
    (reachedStep? contract rows n initial) (← plan)

/-- Check every crossing against the supplied rows, indexed by source
unit id. Even a literal pair must pass the summary and conflict checks.
Unchanged units are not certified. The result is equality of the complete
machine executions at this initial state and bound. -/
def checkFootprintSchedule? (rows : UnitSummaries) (us vs : List LinkedUnit)
    (n : Nat) (initial : State w) :=
  schedule? .empty (some rows) us vs n initial

/-- Infer summaries for reached lexical exchanges within a common scope.
Retain the universal literal fast path and concrete cross-scope/call proofs. -/
def checkSchedule? (us vs : List LinkedUnit) (n : Nat) (initial : State w)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs)
    (contract : MachineProjection.Contract w := .empty) :=
  schedule? contract none us vs n initial plan

/-- Check literal exchanges for all initial states at fuel `n+2`, including
final captures and suffix scopes. Placement checks fuel zero and one
separately. Conditional reads use `checkSchedule?` instead. -/
def checkStatic? (us vs : List LinkedUnit) (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (EqualRuns us vs)) := do
  let run := fun (units : List LinkedUnit) (w : World) (n : Nat) =>
    (Machine.runUnits (n+2) units : M w Unit)
  let ⟨same⟩ ← replay run (fun h => funext fun w => funext (h w))
    us vs (fun pre a b tail => do
      let ⟨step⟩ ← literalStep? pre a b tail
      return ⟨funext fun w => funext (step w)⟩) (← plan)
  return ⟨fun w n => congrFun (congrFun same w) n⟩

end EsmSplit.Approaches.Operations.MachineExchange

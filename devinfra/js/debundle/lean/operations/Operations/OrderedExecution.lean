module

public import Operations.MachineCheckpoint
public import Operations.MachineScopeCheck
public import Operations.OrderedCall
public import EsmSplit.CoreJS.PrimitiveLiteral
public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.OrderedLinks
public import EsmSplit.CoreJS.SuspendingFuel
public import EsmSplit.CoreJS.UnitMatch
import Operations.MachineRead

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedMachine

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {w : World}

private theorem inert_step {stmt : Stmt} (idle : stmt.inert = true) (env : Env) (n : Nat) :
    (Machine.execStmt (n+1) env stmt : M w Flow) =
      Machine.run n (.ret (.flow .normal), []) >>= Machine.Ret.flow? := by
  cases stmt with
  | varDecl _ | funDecl _ => rfl
  | «opaque» code decls funs free action =>
    simp only [Stmt.inert] at idle
    cases decls with
    | nil =>
      cases action with
      | closures fs => cases fs with
        | nil => rfl
        | cons => simp at idle
      | world => simp at idle
    | cons => simp at idle
  | _ => simp [Stmt.inert] at idle

/-- Inert statements cost two machine ticks (enter and return). -/
theorem filter_inert (n : Nat) (us : List LinkedUnit) (s : State w) (root : s.region = 0) :
    Machine.runUnits (n + 2) us s =
      Machine.runUnits (n + 2) (us.filter fun u => !u.stmt.inert) s := by
  induction us generalizing s with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    cases idle : stmt.inert with
    | true =>
      have step : (inRegion id (Machine.execStmt (n+2) env stmt) : M w Flow) =
          fun t => .ok .normal {t with region := 0} := by
        rw [inert_step idle env (n+1)]
        rfl
      have reset : {s with region := 0} = s := by cases s; simp_all
      simp only [Machine.runUnits, step, List.filter_cons, idle,
        Bool.not_true, Bool.false_eq_true, ↓reduceIte]
      change Machine.runUnits (n + 2) us { s with region := 0 } = _
      rw [reset]
      exact ih s root
    | false =>
      simp only [List.filter_cons, idle, Bool.not_false, ↓reduceIte, Machine.runUnits, M.bind_apply]
      cases h : inRegion id (Machine.execStmt (n + 2) env stmt) s with
      | ok f next =>
        obtain ⟨_, _, rfl⟩ := inRegion_ok_state h
        exact ih _ rfl
      | _ => rfl

open Machine

theorem direct_same {env env' : Env} {x f : Name} (h : env.vars.lookup x = env'.vars.lookup x)
    (read : env.vars.lookup f = env'.vars.lookup f) (n : Nat) :
    (Machine.execStmt (n + 8) env (.decl .const x (.call (.var f) [])) : M w Flow) =
      Machine.execStmt (n + 8) env' (.decl .const x (.call (.var f) [])) :=
  OrderedCall.declaration h read (.inl rfl) .const (n+6)

/-- A primitive literal puts its value directly on the declaration frame. -/
theorem literalTwo {e : Expr} {v : Val} (hit : e.literalValue? = some v)
    (env : Env) (kind : DeclKind) (x : Name) (n : Nat) :
    (Machine.execStmt (n+2) env (.decl kind x e) : M w Flow) =
      (Machine.run n (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) := by
  cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at hit <;> subst hit <;> rfl

theorem literal {e : Expr} {v : Val} (hit : e.literalValue? = some v)
    (env : Env) (kind : DeclKind) (x : Name) (n : Nat) :
    (Machine.execStmt (n+8) env (.decl kind x e) : M w Flow) =
      (Machine.run (n+6) (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) :=
  literalTwo hit env kind x (n+6)

def elements? : List Expr → Option (List Val)
  | [] => some []
  | e :: es => do return (← e.literalValue?) :: (← elements? es)

/-- Consume the head literal without evaluating the remaining elements. -/
theorem literalHead {e : Expr} {v : Val} (lit : e.literalValue? = some v)
    (env : Env) (tail : List Expr) (k : List Frame) (n : Nat) :
    (Machine.run (n+3) (.args env (e :: tail), k) : M w Ret) =
      Machine.run n (.args env tail, .argTail [v] :: k) := by
  cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;> subst v <;> rfl

/-- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
for ordinary elements. Evaluation threads the post-state of each element
into the next. The defaults describe state-preserving one-tick reads,
which cost four ticks each plus one to finish the empty tail. -/
def Arguments (s : State w) (env : Env) (es : List Expr) (vs : List Val)
    (next : State w := s) (cost : Nat := 4 * vs.length + 1) : Prop :=
  ∀ k n, Machine.run n (.args env es, k) s =
    Machine.run (n - cost) (.ret (.vals vs), k) next

variable {s : State w} {env : Env} {es : List Expr} {vs : List Val}

theorem Arguments.nil : Arguments s env [] [] := by
  intro k n
  cases n <;> rfl

/-- Enter the element, resume its head frame and prepend its value to the
completed tail. Each of these transitions consumes one tick. -/
theorem Arguments.cons {e : Expr} {v : Val} {r t : State w} {i j : Nat}
    (plain : e.argument.1 = false)
    (head : ∀ k n, Machine.run (n+i) (.expr env e, k) s = Machine.run n (.ret (.val v), k) r)
    (tail : Arguments r env es vs t j) : Arguments s env (e :: es) (v :: vs) t (j+i+3) := by
  have step (k : List Frame) (n : Nat) : Machine.run (n+(i+2)) (.args env (e :: es), k) s =
      Machine.run n (.args env es, .argTail [v] :: k) r := by
    have arg : e.argument = (false, e) := by cases e <;> first | rfl | contradiction
    rw [show n+(i+2) = n+1+i+1 by omega]
    change ((Next.over k <$> guarded (enter (hooks w (n+1+i))
      (.args env (e :: es)))) >>= Machine.run (n+1+i)) s = _
    rw [Machine.enter, arg]
    change Machine.run (n+1+i) (.expr env e, .argHead env false es :: k) s = _
    rw [head]
    rfl
  intro k n
  by_cases short : n ≤ i+2
  · rw [Nat.sub_eq_zero_of_le (by omega)]
    rcases (Machine.Suspending.mono n (i+2) short).run (.args env (e :: es), k) s with out | same
    · exact out
    · have h := step k 0
      rw [Nat.zero_add] at h
      exact same.trans h
  obtain ⟨n, rfl⟩ : ∃ m, n = m+(i+2) := ⟨n-(i+2), by omega⟩
  rw [step, tail _ _, show n+(i+2)-(j+i+3) = n-j-1 by omega]
  cases n-j with
  | zero => rfl
  | succ =>
    match vs with
    | [] | [_] | _ :: _ :: _ => rfl

private theorem arguments (hit : elements? es = some vs)
    (env : Env) (k : List Frame) (n : Nat) :
    (Machine.run n (.args env es, k) : M w Ret) =
      Machine.run (n - (4 * vs.length + 1)) (.ret (.vals vs), k) := by
  suffices ∀ s : State w, Arguments s env es vs from funext fun s => this s k n
  intro s
  induction es generalizing vs with
  | nil =>
    simp only [elements?, Option.some.injEq] at hit
    subst vs
    exact Arguments.nil
  | cons e es ih =>
    simp only [elements?, bind, Option.bind_eq_some_iff, pure, Option.some.injEq] at hit
    obtain ⟨v, lit, tail, rest, rfl⟩ := hit
    refine Arguments.cons (i := 1) ?_ (MachineProjection.Reads.literal lit) (ih rest)
    cases e <;> first | rfl | cases lit

def array? : Expr → Option (Nat × Obj)
  | .arr es => do
    let vs ← elements? es
    return (4 * vs.length + 1, arrayObject vs)
  | .prim (.sparseArray holes) es => do
    let vs ← elements? es
    return (4 * vs.length + 1, sparseArrayObject holes vs)
  | _ => none

def arrayRun (env : Env) (kind : DeclKind) (x : Name) (o : Obj) : Nat → M w Ret
  | 0 => outOfFuel
  | n+1 => do
    let a ← alloc o
    Machine.run n (.ret (.val (.obj a)), [.declStmt env kind x])

private theorem arrayStep (env : Env) (kind : DeclKind) (x : Name) (m : Nat)
    (obj : Obj) (next : M w Machine.Next)
    (eq : next = do Machine.give (.val (.obj (← alloc obj)))) :
    (Machine.Next.over [.declStmt env kind x] <$> Machine.guarded next >>= Machine.run m) =
      arrayRun env kind x obj (m+1) := by
  funext s
  simp only [eq, map_eq_pure_bind, Machine.guarded, attempt, M.bind_apply, arrayRun, alloc]
  cases s.heap[s.region]? <;> rfl

theorem arrayDecl {e : Expr} {cost : Nat} {o : Obj} (hit : array? e = some (cost, o))
    (env : Env) (kind : DeclKind) (x : Name) (n : Nat) :
    (Machine.execStmt (n+2) env (.decl kind x e) : M w Flow) =
      (arrayRun env kind x o (n - cost) >>= Ret.flow?) := by
  unfold array? at hit
  split at hit
  all_goals try contradiction
  all_goals
    rename_i es
    simp only [bind, Option.bind_eq_some_iff, pure, Option.some.injEq, Prod.mk.injEq] at hit
    obtain ⟨vs, vals, rfl, rfl⟩ := hit
    unfold Machine.execStmt
    apply M.bind_congr _ (fun _ => rfl)
    first
    | change Machine.run n (.args env es, [.arrayDone, .declStmt env kind x]) = _
    | change Machine.run n (.args env es, [.primArgs (.sparseArray _), .declStmt env kind x]) = _
    rw [arguments vals]
    cases n - (4 * vs.length + 1) with
    | zero => rfl
    | succ m =>
      have sparse (obj : Obj) :
          (do Machine.give (.val (← Val.obj <$> alloc obj)) : M w Machine.Next) =
            (do Machine.give (.val (.obj (← alloc obj)))) := by
        simp only [map_eq_pure_bind, bind_assoc, pure_bind]
      match vs with
      | [] | [_] | _ :: _ :: _ => first | exact arrayStep env kind x m _ _ rfl | exact arrayStep env kind x m _ _ (sparse _)

/-- Allocate only once all dense elements have returned. -/
theorem arrayValues (env : Env) (x : Name) (vs : List Val) (n : Nat) (kind : DeclKind := .const) :
    (Machine.run (n+1) (.ret (.vals vs), [.arrayDone, .declStmt env kind x]) : M w Ret) =
      arrayRun env kind x (arrayObject vs) (n+1) := by
  match vs with
  | [] | [_] | _ :: _ :: _ => exact arrayStep env kind x n _ _ rfl

/-- A singleton lexical element reads its live cell before allocating.
A throw unwinds the argument, array and declaration frames. -/
theorem readArray (env : Env) (x source : Name) (n : Nat) :
    (Machine.execStmt (n+8) env (.decl .const x (.arr [.var source])) : M w Flow) =
      ((readVar env source >>= fun v => arrayRun env .const x (arrayObject [v]) (n+1)) >>= Ret.flow?) := by
  unfold Machine.execStmt
  apply M.bind_congr _ (fun _ => rfl)
  let k := [Frame.argHead env false [], .arrayDone, .declStmt env .const x]
  change (Next.over k <$> guarded (do give (.val (← readVar env source))) >>=
    Machine.run (n+4)) = _
  funext s
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  cases readVar env source s with
  | ok v t => exact congrFun (arrayValues env x [v] n) t
  | _ => rfl

/-- Equal environments permit arbitrary statements. For different environments,
check that the machine only observes the bindings covered by capture agreement. -/
def compatible : List LinkedUnit → List LinkedUnit → Bool
  | [], [] => true
  | u :: us, v :: vs => (decide (u.env = v.env) || MachineScope.supported u.stmt) && compatible us vs
  | _, _ => false

/-- Transfer an ordered schedule at any budget. The caller discharges the
statement obligation for each corresponding pair of active scopes. -/
theorem run_congr {us vs : List LinkedUnit} (same : SameUnits us vs) (n : Nat)
    (step : ∀ p ∈ us.zip vs, Agree p.1.stmt.free p.1.env p.2.env →
      (Machine.execStmt n p.1.env p.1.stmt : M w Flow) =
        Machine.execStmt n p.2.env p.1.stmt) :
    (Machine.runUnits n us : M w Unit) = Machine.runUnits n vs := by
  induction same with
  | nil => rfl
  | @cons u v us vs matched _ ih =>
    obtain ⟨id, stmt, env⟩ := u
    obtain ⟨id', stmt', env'⟩ := v
    obtain ⟨ids, stmts, agree⟩ := matched
    simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at ids stmts agree
    subst id'
    subst stmt'
    simp only [List.zip_cons_cons, List.forall_mem_cons] at step
    rw [Machine.runUnits, Machine.runUnits, step.1 agree, ih step.2]

theorem runTwo {us vs : List LinkedUnit} (same : SameUnits us vs)
    (ok : compatible us vs = true) (n : Nat) :
    (Machine.runUnits (n+2) us : M w Unit) = Machine.runUnits (n+2) vs := by
  apply run_congr same
  clear same
  induction us generalizing vs with
  | nil => simp
  | cons u us ih =>
    cases vs with
    | nil => contradiction
    | cons v vs =>
      simp only [compatible, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at ok
      simp only [List.zip_cons_cons, List.forall_mem_cons]
      refine ⟨fun agree => ?_, ih ok.2⟩
      rcases ok.1 with eq | shape
      · rw [eq]
      · exact MachineScope.statement agree shape n

theorem run_same {us vs : List LinkedUnit} (same : SameUnits us vs)
    (ok : compatible us vs = true) (n : Nat) :
    (Machine.runUnits (n+8) us : M w Unit) = Machine.runUnits (n+8) vs :=
  runTwo same ok (n+6)

def active {p : Program} {d : Display} (l : CheckedLink p w d) :=
  (unitsOf l.linked).filter fun u => !u.stmt.inert

/-- Prepare the full list once for the link boundary and the first tick.
Only the active subsequence participates in alignment and exchanges. -/
structure Rows {p : Program} {d : Display} (link : CheckedLink p w d) where
  full : List LinkedUnit
  units : List LinkedUnit
  all_eq : unitsOf link.linked = full
  active_eq : active link = units

def rows {p : Program} {d : Display} (link : CheckedLink p w d) : Rows link :=
  let full := unitsOf link.linked
  ⟨full, full.filter fun u => !u.stmt.inert, rfl, rfl⟩

structure ScheduleRows {p q : Program} (pair : CheckedProbePair p q) where
  before : Rows pair.before
  after : Rows pair.after

def scheduleRows {p q : Program} (pair : CheckedProbePair p q) : ScheduleRows pair :=
  ⟨rows pair.before, rows pair.after⟩

theorem unique {p : Program} {d : Display} (l r : CheckedLink p w d) : l = r := by
  obtain ⟨a, s, hl⟩ := l
  obtain ⟨b, t, hr⟩ := r
  obtain ⟨rfl, rfl⟩ := Res.ok.inj (hl.symm.trans hr)
  rfl

/-- [BlockDeclarationInstantiation](https://tc39.es/ecma262/#sec-blockdeclarationinstantiation)
has no work without lexical bindings. A function declaration would
itself contribute a lexical name. -/
private theorem enter_empty {ss : List Stmt} (empty : (lexDecls ss).isEmpty = true) (env : Env) :
    (enterBlock env ss : M w Env) = pure env := by
  have none : lexDecls ss = [] := List.isEmpty_iff.mp empty
  have functions : funDecls ss = [] := by
    cases found : funDecls ss with
    | nil => rfl
    | cons f fs =>
      have mem : f ∈ funDecls ss := by simp [found]
      have name := funDecl_name_lex (funDecl_of_mem mem)
      simp [lexNames, none] at name
  unfold enterBlock
  rw [none, functions]
  cases env
  rfl

/-- At one tick a statement may already have inspected the world. Require
a pure first transition before claiming equality below the inert-row bound.
Inspect the original schedules: a filtered-out function still costs a tick.
Entering a body or saving a handler does not run it. Block entry may
allocate cells. A world action with the module receiver (undefined)
exhausts its zero-tick conversation before contacting the host. Converting
other receivers can stop earlier (e.g. symbols), and a direct
[Await](https://tc39.es/ecma262/#sec-await) statement can instead pause. -/
def pureStart : List LinkedUnit → Bool
  | [] => true
  | (_, stmt, env) :: _ => match stmt with
    | .expr e => MachineScope.enters e
    | .block ss | .loop ss .. => (lexDecls ss).isEmpty
    | .forOf kind pattern .. => (lexDecls [.bind kind pattern .undef]).isEmpty
    | .opaque _ _ _ _ .world => decide (env.this = .undef)
    | .opaque .. => stmt.inert
    | _ => true

theorem runUnits_lowFuel {us : List LinkedUnit} (n : Nat) (small : n < 2)
    (safe : n = 1 → pureStart us = true) (s : State w) :
    Machine.runUnits n us s = if us.isEmpty then .ok () s else .fuel := by
  match us with
  | [] => rfl
  | (_, stmt, env) :: _ =>
    match n with
    | 0 => rfl
    | 1 =>
      specialize safe rfl
      cases stmt
      case expr e =>
        rw [Machine.runUnits, Machine.execStmt, MachineScope.enterExpr e safe]
        rfl
      case «opaque» code decls funs free act =>
        cases act with
        | world =>
          obtain ⟨vars, this, home⟩ := env
          have receiver : this = .undef := of_decide_eq_true safe
          subst this
          rfl
        | closures fns =>
          rw [Machine.runUnits, inert_step (stmt := .opaque code decls funs free (.closures fns)) safe env 0]
          rfl
      all_goals try rfl
      all_goals
        simp only [pureStart] at safe
        simp only [Machine.runUnits, Machine.execStmt, Machine.run, Config.stop?, Config.finished?,
          Config.pause?, Machine.step, Machine.enter, enter_empty safe]
        rfl
    | _ + 2 => omega

/-- Compare the whole checkpoint, including suspended frames and pending jobs.
An inert declaration can consume two ticks before the next statement runs. -/
abbrev SameSchedule (p q : Program) := SameScheduleFrom 2 p q

/-- Compare the original schedules before filtering inert declarations.
At zero fuel only emptiness matters. At one tick an initial
[Await](https://tc39.es/ecma262/#sec-await) can already stop the machine. -/
theorem lowFuel {p q : Program} (pair : CheckedProbePair p q)
    (ready : pair.before.ready = pair.after.ready)
    (empty : (unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty)
    (n : Nat) (small : n < 2)
    (left : n = 1 → pureStart (unitsOf pair.before.linked) = true)
    (right : n = 1 → pureStart (unitsOf pair.after.linked) = true) (w : World) (d : Display) :
    beforeJobs w d n p = beforeJobs w d n q := by
  simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d,
    link_from_probe pair.after w d, runUnits_lowFuel n small left, runUnits_lowFuel n small right,
    empty, ready]

/-- Host-dependent reads can be replayed only in worlds satisfying the
selected contract. Keep the scope when lifting an active-row proof. -/
abbrev SameScheduleIn (worlds : World → Prop) (cutoff : Nat) (p q : Program) :=
  ∀ w, worlds w → ∀ d n, beforeJobs w d (n + cutoff) p = beforeJobs w d (n + cutoff) q

/-- Ordered checks and static exchanges both compare active rows. Link
once, then put inert declarations back at the two-tick boundary. -/
theorem SameSchedule.ofActive {worlds : World → Prop} {p q : Program} (pair : CheckedProbePair p q)
    (ready : pair.before.ready = pair.after.ready) (root : pair.before.ready.region = 0)
    (runs : ∀ world, worlds world → ∀ display n,
      Machine.runUnits (n+2) (active pair.before) (linkState world display pair.before.ready) =
      Machine.runUnits (n+2) (active pair.after) (linkState world display pair.before.ready)) :
    SameScheduleIn worlds 2 p q := by
  intro world hw display n
  simp only [beforeJobs, M.bind_apply, link_from_probe pair.before world display,
    link_from_probe pair.after world display, ← ready]
  rw [filter_inert n (unitsOf pair.before.linked) (linkState world display pair.before.ready) root,
    filter_inert n (unitsOf pair.after.linked) (linkState world display pair.before.ready) root]
  exact runs world hw display n

/-- No statement can finish normally in one tick. A modeled
[Await](https://tc39.es/ecma262/#sec-await) may read its operand and stop
immediately; either way the rest of the schedule is never entered. -/
theorem runUnits_one (u : LinkedUnit) (us vs : List LinkedUnit) :
    (Machine.runUnits 1 (u :: us) : M w Unit) = Machine.runUnits 1 (u :: vs) := by
  obtain ⟨id, stmt, env⟩ := u
  funext s
  simp only [Machine.runUnits, M.bind_apply]
  cases hit : inRegion id (Machine.execStmt 1 env stmt) s with
  | ok flow t =>
    obtain ⟨_, done, _⟩ := inRegion_ok_state hit
    unfold Machine.execStmt at done
    obtain ⟨r, _, ran, finish⟩ := bind_ok done
    rw [Machine.run] at ran
    simp only [Config.stop?, Config.finished?] at ran
    cases pause : Config.pause? (W := w) (.stmt env stmt, []) with
    | none =>
      rw [pause] at ran
      obtain ⟨_, _, _, impossible⟩ := bind_ok ran
      cases impossible
    | some action =>
      obtain ⟨read, frames⟩ := action
      simp only [pause, map_eq_pure_bind] at ran
      obtain ⟨_, _, _, paused⟩ := bind_ok ran
      cases paused
      cases finish
  | _ => rfl

/-- Compare the actual first statement, including its allocation region.
For a change of environment, use the statement's continuation proof at
one tick with agreement on its free names. -/
def firstTick? (u v : LinkedUnit) :
    Option (PLift (∀ w : World, (Machine.runUnits 1 [u] : M w Unit) = Machine.runUnits 1 [v])) := do
  let ⟨same⟩ ← sameUnits? [u] [v]
  let proof : Option (PLift (u.env = v.env ∨ MachineScope.ScopedStmt u.stmt)) :=
    if scope : u.env = v.env then some ⟨.inl scope⟩
    else (MachineScope.checkStmt u.stmt).map fun h => ⟨.inr h.down⟩
  let ⟨step⟩ ← proof
  return ⟨fun _ => run_congr same 1 (by
    intro p mem agree
    have hp : p = (u, v) := by simpa using mem
    subst p
    rcases step with eq | body
    · exact congrArg (fun e => Machine.execStmt 1 e u.stmt) eq
    · unfold Machine.execStmt
      exact M.bind_congr (body agree ⟨fun _ _ => rfl, fun _ _ => rfl⟩ 1) (fun _ => rfl))⟩

/-- A statement can use its one tick to enter a lexical scope. Check
[BlockDeclarationInstantiation](https://tc39.es/ecma262/#sec-blockdeclarationinstantiation)
in the actual allocation region: a missing row would stop instead of
running out of fuel. Neither the body nor the loop source runs yet. -/
def fuelAtOne? (s : State World.probe) (u : LinkedUnit) :
    Option (PLift (∀ w d, Machine.runUnits 1 [u] (linkState w d s) = .fuel)) := do
  if safe : pureStart [u] = true then
    return ⟨fun w d => runUnits_lowFuel (us := [u]) 1 (by decide) (fun _ => safe) (linkState w d s)⟩
  let entry := fun (stmt : Stmt) => match stmt with
    | .block ss | .loop ss .. => some ss
    | .forOf kind pat .. => some [.bind kind pat .undef]
    | _ => none
  match found : entry u.stmt with
  | none => none
  | some ss =>
    match result : enterBlock u.env ss { s with region := u.id + 1 } with
    | .ok inner t => return ⟨by
      intro w d
      have made := enterBlock_from_probe result w d
      obtain ⟨id, stmt, env⟩ := u
      cases stmt <;> simp [entry] at found <;> subst ss
      all_goals
        simp only [Machine.runUnits, inRegion, modifyState, Machine.execStmt, Machine.run,
          Config.stop?, Config.finished?, Config.pause?, Machine.step, Machine.enter,
          map_eq_pure_bind, Machine.guarded, attempt, M.bind_apply, linkState] at made ⊢
        rw [made]
        rfl⟩
    | _ => none

/-- Try the inexpensive first-step test before comparing the original
heads. Neither check filters out inert declarations. -/
def SameSchedule.allFuelIn? {worlds : World → Prop} {p q : Program}
    (same : SameScheduleIn worlds 2 p q)
    (pair : CheckedProbePair p q) (ready : pair.before.ready = pair.after.ready)
    (empty : (unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty)
    (units : ScheduleRows pair := scheduleRows pair) :
    Option (PLift (SameScheduleIn worlds 0 p q)) := do
  if safe : (pureStart units.before.full && pureStart units.after.full) = true then
    have original : (pureStart (unitsOf pair.before.linked) && pureStart (unitsOf pair.after.linked)) = true := by
      rwa [units.before.all_eq, units.after.all_eq]
    let ⟨a, b⟩ := Bool.and_eq_true_iff.mp original
    return ⟨by
      intro w hw d n
      match n with
      | 0 | 1 => exact lowFuel pair ready empty _ (by decide) (fun _ => a) (fun _ => b) w d
      | k + 2 => exact same w hw d k⟩
  match left : units.before.full, right : units.after.full with
  | u :: us, v :: vs =>
    let step : Option (PLift (∀ w d, Machine.runUnits 1 [u] (linkState w d pair.before.ready) =
        Machine.runUnits 1 [v] (linkState w d pair.before.ready))) := do
      if let some ⟨sameHead⟩ := firstTick? u v then
        return ⟨fun w _ => congrFun (sameHead w) _⟩
      let ⟨a⟩ ← fuelAtOne? pair.before.ready u
      let ⟨b⟩ ← fuelAtOne? pair.before.ready v
      return ⟨fun w d => (a w d).trans (b w d).symm⟩
    let ⟨step⟩ ← step
    return ⟨by
      intro w hw d n
      match n with
      | 0 => exact lowFuel pair ready empty 0 (by decide) (by simp) (by simp) w d
      | 1 =>
        simp only [Nat.add_zero, beforeJobs, M.bind_apply, link_from_probe pair.before w d,
          link_from_probe pair.after w d, units.before.all_eq, units.after.all_eq, left, right, ← ready]
        rw [runUnits_one u us [], runUnits_one v vs [], step w d]
      | k + 2 => exact same w hw d k⟩
  | _, _ => none

def SameSchedule.allFuel? {p q : Program} (same : SameSchedule p q)
    (pair : CheckedProbePair p q) (ready : pair.before.ready = pair.after.ready)
    (empty : (unitsOf pair.before.linked).isEmpty = (unitsOf pair.after.linked).isEmpty)
    (units : ScheduleRows pair := scheduleRows pair) :
    Option (PLift (SameScheduleFrom 0 p q)) := do
  let ⟨all⟩ ← SameSchedule.allFuelIn? (worlds := fun _ => True)
    (fun w _ => same w) pair ready empty units
  return ⟨fun w => all w trivial⟩

/-- The machine agrees before the drain, including any captured continuations.
For the first two budgets we also need to rule out effects on the first tick. -/
structure Evidence (p q : Program) : Prop where
  units : ∀ {world : World} {display : Display} (left : CheckedLink p world display)
    (right : CheckedLink q world display) (n : Nat),
    (2 ≤ n ∨ (pureStart (unitsOf left.linked) && pureStart (unitsOf right.linked)) = true) →
    Machine.runUnits n (unitsOf left.linked) left.ready =
      Machine.runUnits n (unitsOf right.linked) right.ready

/-- The probe fixes the actual linked scopes and hoisted captures for all
worlds and displays. Only the two smallest bounds need a separate check. -/
theorem evidence {p q : Program} {d : Display} (proof : OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d)
    (ok : compatible (active l) (active r) = true) : Evidence p q := by
  obtain ⟨pair, ready, root, empty, same, _⟩ := proof
  rw [unique l (pair.before.forWorld w d), unique r (pair.after.forWorld w d)] at ok
  have schedule := SameSchedule.ofActive (worlds := fun _ => True) pair ready root
    (fun _ _ _ n => congrFun (runTwo same ok n) _)
  constructor
  intro world display left right n bound
  have checkpoint : beforeJobs world display n p = beforeJobs world display n q := by
    by_cases small : n < 2
    case neg =>
      obtain ⟨k, rfl⟩ : ∃ k, n = k + 2 := ⟨n-2, by omega⟩
      exact schedule world trivial display k
    have safe := bound.resolve_left (by omega)
    rw [unique left (pair.before.forWorld world display), unique right (pair.after.forWorld world display)] at safe
    obtain ⟨a, b⟩ := Bool.and_eq_true_iff.mp safe
    exact lowFuel pair ready empty n small (fun _ => a) (fun _ => b) world display
  simpa only [beforeJobs, M.bind_apply, left.equation, right.equation] using checkpoint

/-- Refuse an unsupported scope change before certifying the schedule.
The structural link proof already checks active order and captured cells. -/
def certify {p q : Program} {d : Display} (proof : OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d)
    (left : Rows l := rows l) (right : Rows r := rows r) : Option (PLift (Evidence p q)) :=
  if ok : compatible left.units right.units = true then
    some ⟨evidence proof l r (by rwa [left.active_eq, right.active_eq])⟩
  else none

theorem beforeDrain {p q : Program} {d : Display} (proof : OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d)
    (ok : compatible (active l) (active r) = true) (n : Nat) :
    Machine.runUnits (n+8) (unitsOf l.linked) l.ready =
      Machine.runUnits (n+8) (unitsOf r.linked) r.ready :=
  (evidence proof l r ok).units l r (n+8) (.inl (by omega))

theorem Evidence.run {p q : Program} {d : Display} (ev : Evidence p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat)
    (bound : 2 ≤ n ∨ (pureStart (unitsOf l.linked) && pureStart (unitsOf r.linked)) = true) :
    Machine.runProgram w d n p = Machine.runProgram w d n q :=
  Machine.Suspending.run_eq_of_units l r (ev.units l r n bound)

/-- Two layouts checked against the same installation need no small-bound
purity assumption on that installation to compare their checkpoints. -/
theorem SameSchedule.ofCommon {p q r : Program} (left : SameSchedule p q) (right : SameSchedule p r) :
    SameSchedule q r :=
  SameScheduleFrom.ofCommon left right

/-- Certify the linked schedules before specializing to a host world,
presentation or budget. The probe fixes both starts without replay. -/
theorem Evidence.schedule {p q : Program} (ev : Evidence p q) (pair : CheckedProbePair p q) :
    SameSchedule p q := by
  intro w d n
  let l := pair.before.forWorld w d
  let r := pair.after.forWorld w d
  simp only [beforeJobs, M.bind_apply, l.equation, r.equation]
  exact ev.units l r (n + 2) (.inl (by omega))

/-- Even when the first tick differs, the complete result (including
any abrupt outcome) is the same in every world and display. -/
theorem Evidence.ends {p q : Program} (ev : Evidence p q) (pair : CheckedProbePair p q)
    (world : World) (display : Display) (result : Res world Unit) :
    Machine.Suspending.Ends world display p result ↔ Machine.Suspending.Ends world display q result :=
  (ev.schedule pair).ends world display result

theorem ordered {p q : Program} {d : Display} (proof : OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d)
    (ok : compatible (active l) (active r) = true) (n : Nat) :
    Machine.runProgram w d (n+8) p = Machine.runProgram w d (n+8) q :=
  (evidence proof l r ok).run l r (n+8) (.inl (by omega))

end EsmSplit.Approaches.Operations.OrderedMachine

end

module

public import Operations.OrderedDelivery

@[expose] public section

namespace EsmSplit.Approaches.Operations.SecondSite

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink DisplayMove DisplayWriter
open RetainedCallback (withHostState)
open CallbackStartup (identity startupFuel)

inductive Stage where
  | initial | resolved | calling | waiting | confirming | completed | propagated | failed
  deriving DecidableEq

def confirmation := "callback confirmation"

def reject : Request × Stage := (.unknown "unexpected ordered callback interaction", .failed)

/-- The second global becomes available only after the caught TDZ report.
It must receive the original handle, and acknowledges without reentry. -/
def world (spec : CallbackStartup.Spec) (second : String) (propagate : Bool := false) : World where
  σ := Stage
  init := .initial
  hostRef := fun
    | .binding name, .initial =>
      if name = spec.binding then some (.identity identity, .resolved) else none
    | .binding name, .waiting =>
      if name = second then some (.identity confirmation, .confirming) else none
    | _, _ => none
  talk := fun
    | .host id (.prim .undef) [.handle 0] false, .resolved =>
      if id = identity then (.call (.handle 0) (.prim .undef) [.prim (.bool spec.first)], .calling)
      else reject
    | .threw (.error .reference msg), .calling =>
      if msg = diagnostic spec.late then
        if propagate then (.throw (.error .reference msg), .propagated) else (.done (.prim .undef), .waiting)
      else reject
    | .host id (.prim .undef) [.handle 0] false, .confirming =>
      if id = confirmation then (.done (.prim .undef), .completed) else reject
    | _, _ => reject
  step := fun _ _ _ _ => (.unknown "unexpected primitive host call", .failed)

def unit (id : Nat) (host arg : Name) (env : Env) : LinkedUnit :=
  (id, .expr (.call (.prim (.globalRef host) []) [.var arg]), env)

structure Sites (state : GraphState) (spec : CallbackStartup.Spec) (second : Name) where
  id : Nat
  host : Name
  arg : Name
  env : Env
  e : Evidence state [unit id host arg env]
  binding : e.site.host = spec.binding
  argument : e.checked.names.lookup spec.callback = some e.checked.fnCell
  expected : e.late = spec.late
  nextHost : host = second
  distinct : second ≠ spec.binding
  target : env.vars.lookup arg = some e.checked.fnCell
  external : modeledRealmAddr? (.host identity) = none
  route : hostFallback (e.site.atHost (world spec second) [] Stage.resolved) identity e.checked.fn

variable {state : GraphState} {spec : CallbackStartup.Spec} {second : Name}

def Sites.delivery (v : Sites state spec second) (p : Bool) :
    Delivery v.e.site (world spec second p) [.prim (.bool spec.first)] p where
  handle := identity
  registered := Stage.resolved
  calling := Stage.calling
  returned := if p then Stage.propagated else Stage.waiting
  lookup := by simp [world, v.binding]
  external := v.external
  ask := by simp [world]
  opaqueReply := rfl
  onThrow := by cases p <;> simp [world, v.expected]

def Sites.atSecond (v : Sites state spec second) (d : Display) :=
  withHostState {v.e.derived.done (v.delivery false) d with region := v.id + 1} Stage.confirming

structure Pair (state : GraphState) (spec : CallbackStartup.Spec) (second : Name)
    extends Sites state spec second where
  outside : modeledRealmAddr? (.host confirmation) = none
  fallback : hostFallback (toSites.atSecond []) confirmation e.checked.fn

def validate (state : GraphState) (spec : CallbackStartup.Spec) (second : Name) :
    Except String (Pair state spec second) := do
  let ⟨[(id, .expr (.call (.prim (.globalRef host) []) [.var arg]), env)], e⟩ ← deriveWithTail state 1
    | throw "expected a final confirmation call"
  let ⟨binding⟩ ← verify (e.site.host = spec.binding) "unexpected registration host"
  let ⟨argument⟩ ← verify (e.checked.names.lookup spec.callback = some e.checked.fnCell)
    "registration argument is not the configured export"
  let ⟨expected⟩ ← verify (e.late = spec.late) "unexpected callback result binding"
  let ⟨nextHost⟩ ← verify (host = second) "unexpected confirmation host"
  let ⟨distinct⟩ ← verify (second ≠ spec.binding) "expected distinct registration and confirmation hosts"
  let ⟨target⟩ ← verify (env.vars.lookup arg = some e.checked.fnCell) "different confirmation argument"
  let ⟨external⟩ ← verify (modeledRealmAddr? (.host identity) = none) "registration identity is intrinsic"
  let ⟨route⟩ ← verify (hostFallback (e.site.atHost (world spec second) [] Stage.resolved) identity e.checked.fn = true)
    "registration bypasses host dispatch"
  let sites : Sites state spec second :=
    ⟨id, host, arg, env, e, binding, argument, expected, nextHost, distinct, target, external, route⟩
  let ⟨outside⟩ ← verify (modeledRealmAddr? (.host confirmation) = none) "confirmation identity is intrinsic"
  let ⟨fallback⟩ ← verify (hostFallback (sites.atSecond []) confirmation e.checked.fn = true)
    "confirmation bypasses host dispatch"
  return ⟨sites, outside, fallback⟩

theorem Pair.secondCall (v : Pair state spec second) (d : Display) (n : Nat) :
    let s := v.e.derived.done (v.delivery false) d
    Machine.runUnits true (startupFuel n) [unit v.id v.host v.arg v.env] s =
      .ok () (withHostState s Stage.completed) := by
  intro s
  let c := v.e.checked
  let inner := {s with region := v.id + 1}
  let t := v.atSecond d
  have callee : readObservedRef (.binding v.host) inner =
      .ok (.host confirmation) t := by
    have lookup : (world spec second).hostRef (.binding v.host) inner.world.state =
        some (.identity confirmation, Stage.confirming) := by
      change (world spec second).hostRef (.binding v.host) Stage.waiting = _
      simp [world, v.nextHost]
    have read : readHostRef (.binding v.host) inner = .ok (.host confirmation) t := by
      exact readHostRef_direct inner lookup
    rw [readObservedRef, M.bind_apply, read]
    rfl
  have saved : t.cellAt v.e.checked.fnCell = some ⟨some (.obj c.fn), c.mutable⟩ :=
    v.e.derived.savedAfter (v.delivery false) d
  have read : readVar v.env v.arg t = .ok (.obj c.fn) t := by
    simp only [readVar, v.target, M.bind_apply, getState, saved]
    rfl
  have route : hostFallback t confirmation c.fn := v.fallback
  have hand : toW (.obj c.fn) t = .ok (.handle 0) t := by
    have idx : (#[c.fn]).findIdx? (· == c.fn) = some 0 := by
      rw [Array.findIdx?_eq_some_iff_getElem]
      simp
    simp only [toW, show t.world.handed = #[c.fn] from rfl, idx]
  have finish : Machine.converse true (deliveryFuel n + 1) hostCode []
      (.host confirmation (.prim .undef) [.handle 0] false) t =
      .ok .undef (withHostState t Stage.completed) := by
    rw [Machine.converse]
    rfl
  have dispatch := CallbackStartup.dispatchStmt callee read route hand n
  unfold inner at dispatch
  rw [Machine.runUnits]
  simp only [unit, CoreJS.inRegion, M.bind_apply, modifyState, dispatch, finish]
  rfl

def Pair.Observed (v : Pair state spec second) (program : Program) (d : Display) (n : Nat) : Prop :=
  let c := v.e.checked
  let normal := withHostState (v.e.derived.done (v.delivery false) d) Stage.completed
  let abrupt := withHostState (v.e.derived.thrown (v.delivery true) d) Stage.propagated
  Machine.runProgram true (world spec second) d (startupFuel n) program = .ok () normal ∧
  fromW (.handle 0) normal = .ok (.obj c.fn) normal ∧
  readCell c.fnCell normal = .ok (.obj c.fn) normal ∧
  readCell c.cell normal = .ok (.bool spec.first) normal ∧
  readCell v.e.snapshot.delayed normal = .ok (.bool spec.first) normal ∧
  Machine.runProgram true (world spec second true) d (startupFuel n) program =
    .throw (.error .reference (diagnostic spec.late)) abrupt ∧
  readCell c.cell abrupt = .ok (.bool spec.first) abrupt ∧
  abrupt.cellAt v.e.snapshot.delayed = some ⟨none, true⟩

theorem Pair.observe (v : Pair state spec second) (d : Display) (n : Nat) :
    v.Observed state.installed d n := by
  let e := v.e
  have run (p : Bool) := CallbackStartup.machineStartup (e := v.e) (v.delivery p) d
    (show hostFallback (v.e.site.atHost (world spec second p) d (v.delivery p).registered)
      (v.delivery p).handle v.e.checked.fn from v.route) n
  obtain ⟨_, live, snapshot⟩ := e.derived.retained (v.delivery false) d
  obtain ⟨retained, kept⟩ := survives (s := e.site.entered (world spec second true) d Stage.calling)
    e.derived.active e.checked.live spec.first
  unfold Observed
  intro c normal abrupt
  refine ⟨?_, rfl, ?_, ?_, ?_, ?_, ?_, kept _ _ e.snapshot.separate e.snapshot.uninitialized⟩
  · rw [run false]
    simp only [Bool.false_eq_true, ↓reduceIte, M.bind_apply]
    erw [v.secondCall d n]
    rfl
  · have saved : normal.cellAt c.fnCell = some ⟨some (.obj c.fn), c.mutable⟩ :=
      e.derived.savedAfter (v.delivery false) d
    simp only [readCell, M.bind_apply, getState, saved]; rfl
  · have same : normal.cellAt c.cell = some ⟨some (.bool spec.first), true⟩ := live
    simp only [readCell, M.bind_apply, getState, same]; rfl
  · have same : normal.cellAt v.e.snapshot.delayed = some ⟨some (.bool spec.first), true⟩ := snapshot
    simp only [readCell, M.bind_apply, getState, same]; rfl
  · rw [run true]
    simp only [↓reduceIte, v.expected]
    rfl
  · have same : abrupt.cellAt c.cell = some ⟨some (.bool spec.first), true⟩ := retained
    simp only [readCell, M.bind_apply, getState, same]; rfl

/-- The checker admits hoisted declarations, Boolean initializers, the
lexical copy and direct host calls. Transferring these statements requires
agreement only on their free bindings, not equality of whole scopes. -/
private def Stable (stmt : CoreJS.Stmt) : Prop :=
  ∀ {a b : Env}, Agree stmt.free a b → ∀ (w : World) (n : Nat),
    (Machine.execStmt true (startupFuel n) a stmt : M w Flow) =
      Machine.execStmt true (startupFuel n) b stmt

private theorem stableCall (host arg : Name) :
    Stable (.expr (.call (.prim (.globalRef host) []) [.var arg])) := by
  intro a b agree w n
  have eq := agree.vars arg (by simp [Stmt.free, Expr.free, freeExprs])
  erw [CallbackStartup.registrationStmt a host arg (n + 26),
    CallbackStartup.registrationStmt b host arg (n + 26), readVar_agree eq]

private theorem stablePrefix {us : List LinkedUnit} {s t : State World.probe}
    (checked : initializeCells us s = some t) : ∀ u ∈ us, Stable u.stmt := by
  induction us generalizing s with
  | nil => simp
  | cons u rest ih =>
    obtain ⟨id, stmt, env⟩ := u
    unfold initializeCells at checked
    split at checked
    · simp only [List.forall_mem_cons]
      exact ⟨by intro a b agree w n; rfl, ih checked⟩
    · split at checked
      · simp only [List.forall_mem_cons]
        refine ⟨?_, ih checked⟩
        intro a b agree w n
        rename_i x bit _ cell found
        have dest := agree.vars x (by simp [Stmt.free])
        exact congrArg (fun (m : M w Machine.Ret) => m >>= Machine.Ret.flow?)
          (OrderedGlobalRead.finish dest .let_ (n + 39) (.bool bit))
      · contradiction
    · contradiction

private theorem transfer {us vs} (same : SameUnits us vs)
    (ok : ∀ u ∈ us, Stable u.stmt) (w : World) (n : Nat) :
    (Machine.runUnits true (startupFuel n) us : M w Unit) = Machine.runUnits true (startupFuel n) vs := by
  induction same with
  | nil => rfl
  | @cons u v us vs matched _ ih =>
    obtain ⟨id, stmt, env⟩ := u
    obtain ⟨id', stmt', env'⟩ := v
    obtain ⟨ids, stmts, agree⟩ := matched
    simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at ids stmts agree
    subst id'
    subst stmt'
    simp only [List.forall_mem_cons, LinkedUnit.stmt] at ok
    rw [Machine.runUnits, Machine.runUnits, ok.1 agree w n, ih ok.2]

theorem Pair.layout (v : Pair state spec second) (w : World) (d : Display) (n : Nat) :
    Machine.runProgram true w d (startupFuel n) state.installed =
      Machine.runProgram true w d (startupFuel n) state.layout.installed := by
  let e := v.e
  have stable : ∀ u ∈ unitsOf e.checked.link.linked, Stable u.stmt := by
    rw [← List.take_append_drop e.k (unitsOf e.checked.link.linked), e.site.suffix, e.snapshot.rest]
    simp only [List.forall_mem_append, List.forall_mem_cons, List.not_mem_nil, false_implies,
      implies_true, and_true]
    refine ⟨stablePrefix e.checked.startup, stableCall _ _, ?_, stableCall _ _⟩
    intro a b agree w n
    exact OrderedGlobalRead.variableDeclaration (agree.vars _ (by simp [Stmt.free]))
      (agree.vars _ (by simp [Stmt.free, Expr.free])) .let_ (n + 33)
  obtain ⟨pair, ready, root, _, same, _⟩ := state.orderedLinks e.checked.ordered
  rw [OrderedMachine.unique e.checked.link pair.before] at stable
  apply Machine.Suspending.run_eq_of_units (pair.before.forWorld w d) (pair.after.forWorld w d)
  change Machine.runUnits true (n + 41) (unitsOf pair.before.linked) (linkState w d pair.before.ready) =
    Machine.runUnits true (n + 41) (unitsOf pair.after.linked) (linkState w d pair.after.ready)
  rw [← ready, OrderedMachine.filter_inert (n + 39) (unitsOf pair.before.linked) (linkState w d pair.before.ready) root,
    OrderedMachine.filter_inert (n + 39) (unitsOf pair.after.linked) (linkState w d pair.before.ready) root]
  exact congrFun (transfer same (fun u hu => stable u (List.mem_filter.mp hu).1) w n) _

theorem Pair.output (v : Pair state spec second) (d : Display) (n : Nat) :
    v.Observed state.layout.installed d n := by
  have source := v.observe d n
  unfold Observed at source ⊢
  rw [← v.layout (world spec second) d n, ← v.layout (world spec second true) d n]
  exact source

variable {ps : List HostPromise} {entry : String} {input : GraphInput} {initial : GraphState}
    {existing : List String} {move : MoveOperation} {rename : RenameOperation} {actual : Except String Program}

def Pair.Comparison (v : Pair state spec second) (source output : Program) : Prop :=
  let c := v.e.checked
  let d : Display := [(c.scalar, c.printed)]
  presentation state = .ok (c.scalar, c.printed) ∧
  d.render c.scalar ≠ Display.render [] c.scalar ∧
  d.render c.key = Display.render [] c.key ∧
  (∃ before after, Published source (world spec second) [] before ∧
    Published output (world spec second) d after ∧ before.Perm after ∧
    (spec.callback, c.fnCell) ∈ before ∧ (v.e.valueName, c.cell) ∈ before) ∧
  ∀ n, v.Observed source [] n ∧ v.Observed output d n

/-- Both policies execute the decoded layout. Only normal startup can
publish; the propagated run is a comparison on those same files. -/
theorem integrated
    (initialized : GraphState.init ps entry input = .ok initial)
    (accepted : applyAll (·.apply · existing) initial [.move move, .rename rename] = .ok state)
    (v : Pair state spec second) (read : state.Readback false actual) :
    PlacementIntent.Verified initial.before input.widths
      ([Operation.move move, .rename rename].flatMap Operation.moveOps) actual ∧
    ∃ candidate, reinstall actual state.templates = .ok candidate ∧
      v.Comparison initial.installed candidate := by
  let c := v.e.checked
  have placed := GraphState.applyAll_placement initialized accepted
  have distinct : c.key ≠ c.scalar := fun eq => c.distinct (congrArg DisplayKey.spelling eq)
  refine ⟨placed.readback read.decoded, _, read.installed, c.table, ?_, ?_, ?_, ?_⟩
  · simpa [Display.render] using c.changed
  · unfold c at distinct
    simp [Display.render, List.lookup, beq_eq_false_iff_ne.mpr distinct]
  · have links := GraphState.applyAll_orderedLinks accepted c.ordered
    obtain ⟨names, output, src, dest, perm⟩ := links.sameExports (world spec second)
    obtain ⟨before, after, old, matched, same⟩ := (state.orderedLinks c.ordered).sameExports (world spec second)
    rw [exports, link_from_probe c.link (world spec second) [], readExports, c.resolved] at old
    cases old
    rw [dest] at matched
    cases matched
    obtain ⟨pair, _⟩ := links
    exact ⟨names, output, published_of_exports pair.before [] src, published_of_exports pair.after _ dest,
      perm, perm.mem_iff.mpr (same.mem_iff.mp (lookup_mem v.argument)),
      perm.mem_iff.mpr (same.mem_iff.mp c.exported)⟩
  intro n
  rw [← (GraphState.applyAll_context accepted).1]
  exact ⟨v.observe [] n, v.output _ n⟩

def PublishedLog (ps : List HostPromise) (entry : String) (input : GraphInput)
    (requests : List Operation) (existing : List String) (keepGoing : Bool)
    (v : Pair state spec second) (actual : Except String Program) : Prop :=
  keepGoing = false → ∀ move rename, requests = [.move move, .rename rename] →
    ∃ initial, GraphState.init ps entry input = .ok initial ∧
      applyAll (·.apply · existing) initial requests = .ok state ∧
      PlacementIntent.Verified initial.before input.widths (requests.flatMap Operation.moveOps) actual ∧
      ∃ candidate, reinstall actual state.templates = .ok candidate ∧
        v.Comparison initial.installed candidate

theorem published {requests keepGoing}
    (log : OrderedDelivery.Accepted ps entry input requests existing keepGoing state)
    (v : Pair state spec second) (read : state.Readback false actual) :
    PublishedLog ps entry input requests existing keepGoing v actual := by
  intro strict move rename shape
  subst requests
  obtain ⟨initial, initialized, accepted⟩ := log strict
  exact ⟨initial, initialized, accepted, integrated initialized accepted v read⟩

end EsmSplit.Approaches.Operations.SecondSite

end

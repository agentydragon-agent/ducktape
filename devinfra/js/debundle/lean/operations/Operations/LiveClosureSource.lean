module

public import Operations.CallableReceiver
public import EsmSplit.CoreJS.Fuel
public import EsmSplit.CoreJS.InvocationFrame
public import EsmSplit.CoreJS.Split

public section

namespace EsmSplit.Approaches.Operations.LiveClosureSource

open CoreJS ModuleFiles

variable {plan : CallableReceiver.Plan} {tree : Readback}

/-- A partial immutable view. Neither program gets an independent text parameter.
The evidence relates each answered key to both raw slices for this realization. -/
structure View (plan : CallableReceiver.Plan) (tree : Readback) where
  physical : GraphRealization.Realized plan.input plan.initial plan.final plan.ops tree
  rows : List ((Nat × Nat) × String)
  unique : (rows.map Prod.fst).Nodup
  verified : ∀ k text, (k, text) ∈ rows →
    ∃ e : CallableSource.Evidence plan.input plan.initial plan.final tree k.1 k.2, e.text = text

/-- Test adapter: select keys, never texts. An unavailable slice stays absent. -/
def view? (plan : CallableReceiver.Plan) (tree : Readback) (keys : List (Nat × Nat)) :
    Option (View plan tree) := do
  let ⟨checked⟩ ← (GraphRealization.check plan.input plan.initial plan.final tree).toOption
  let rows := keys.filterMap fun k =>
    (CallableSource.check? checked k.1 k.2).map fun e => (k, e.text)
  if distinct : (rows.map Prod.fst).Nodup then
    return ⟨checked.strict plan.initialized plan.moved, rows, distinct, by
      intro k text mem
      obtain ⟨key, _, hit⟩ := List.mem_filterMap.mp mem
      obtain ⟨e, _, eq⟩ := Option.map_eq_some_iff.mp hit
      cases eq
      exact ⟨e, rfl⟩⟩
  else none

private def authentic (o : Obj) : Bool :=
  match o.code with
  | some (.host name) => name == IntrinsicName.functionPrototypeToString
  | _ => false

private def site? (o : Obj) : Option (Nat × Nat) := do
  let some (.closure f _ _) := o.code | none
  if f.kind = .normal then f.sourceSite else none

/-- [Function.prototype.toString](https://tc39.es/ecma262/#sec-function.prototype.tostring)
for a verified ordinary closure only. This read is after evaluation of the
receiver, method and arguments. No conversion to a host handle occurs. -/
def read {W : World} (view : View plan tree) (addr : Addr) : M W Val := do
  if authentic (← getNonProxyObj functionToString) then
    let receiver ← getNonProxyObj addr
    let some text := (site? receiver).bind (fun key => view.rows.lookup key) |
      unknown "unverified ordinary callable source"
    return .str text
  else unknown "unverified Function.prototype.toString"

/-- Opt in only at an actual call of the intrinsic object. An override is
ordinary code, even if obtained under the same property key. -/
@[expose] def dispatch (view : View plan tree) (fuel : Nat) : Call World.probe :=
  fun callee this args =>
    match fuel, callee, this with
    | _ + 1, .obj a, .obj addr =>
      if a = functionToString then read view addr else callFn fuel callee this args
    | _, _, _ => callFn fuel callee this args

variable (view : View plan tree)

/-- At the actual call boundary the ordinary receiver selects exactly one
lookup. A missing row is an uncatchable stop, even if the function runs. -/
theorem dispatch_lookup {s : State World.probe} {method addr receiver f closed fields key}
    (found : s.objAt functionToString = some method) (plain : method.proxy = none)
    (code : method.code = some (.host IntrinsicName.functionPrototypeToString))
    (live : s.objAt addr = some receiver) (ordinary : receiver.proxy = none)
    (closure : receiver.code = some (.closure f closed fields))
    (kind : f.kind = .normal) (site : f.sourceSite = some key) (n : Nat) (args : List Val) :
    dispatch view (n + 1) (.obj functionToString) (.obj addr) args s =
      match view.rows.lookup key with
      | some text => .ok (.str text) s
      | none => .unknown (.model "unverified ordinary callable source") s := by
  cases row : view.rows.lookup key <;>
    simp [dispatch, read, getNonProxyObj, M.bind_apply, found, plain, authentic, code,
      live, ordinary, site?, closure, kind, site, row, pure, unknown]

/-- Every successful intrinsic answer came from the current method and receiver,
and returns both the exact authenticated text and the unmodified dispatch state. -/
theorem dispatch_exact {n addr args s v t}
    (ok : dispatch view (n + 1) (.obj functionToString) (.obj addr) args s = .ok v t) :
    t = s ∧ ∃ method receiver f closed fields, ∃ (k : Nat × Nat)
      (e : CallableSource.Evidence plan.input plan.initial plan.final tree k.1 k.2),
      s.objAt functionToString = some method ∧ method.proxy = none ∧
      method.code = some (.host IntrinsicName.functionPrototypeToString) ∧
      s.objAt addr = some receiver ∧ receiver.proxy = none ∧
      receiver.code = some (.closure f closed fields) ∧ f.kind = .normal ∧
      f.sourceSite = some k ∧ view.rows.lookup k = some e.text ∧ v = .str e.text := by
  simp only [dispatch, ↓reduceIte, read] at ok
  obtain ⟨method, s₁, hm, afterMethod⟩ := bind_ok ok
  clear ok
  obtain ⟨found, plain, same⟩ := getNonProxyObj_ok hm
  subst s₁
  have auth : method.code = some (.host IntrinsicName.functionPrototypeToString) := by
    cases h : method.code with
    | none => simp [authentic, h, unknown] at afterMethod
    | some code =>
      cases code <;> try simp [authentic, h, unknown] at afterMethod
      case host name =>
        by_cases he : name = IntrinsicName.functionPrototypeToString
        · rw [he]
        · simp [he, unknown] at afterMethod
  simp only [authentic, auth, beq_self_eq_true, ↓reduceIte] at afterMethod
  obtain ⟨receiver, s₂, hr, result⟩ := bind_ok afterMethod
  clear afterMethod
  obtain ⟨atAddr, ordinary, same⟩ := getNonProxyObj_ok hr
  subst s₂
  cases key : site? receiver with
  | none => simp [key, unknown] at result
  | some k =>
    cases row : view.rows.lookup k with
    | none => simp [key, row, unknown] at result
    | some text =>
      obtain ⟨e, rfl⟩ := view.verified k text (lookup_mem row)
      simp [key, row, pure] at result
      cases h : receiver.code with
      | none => simp [site?, h] at key
      | some code =>
        cases code <;> simp [site?, h] at key
        case closure f closed fields =>
          exact ⟨result.2.symm, method, receiver, f, closed, fields, k, e, found, plain, auth, atAddr,
            ordinary, h, key.1, key.2, row, result.1.symm⟩

theorem read_frame {W : World} {G r R cells A addr} (away : Away r R A)
    (method : A (.obj functionToString)) (receiverSafe : A (.obj addr)) :
    ReachFrame G r R cells A (SafeVal A) (read view addr : M W Val) := by
  unfold read
  apply (reachFrame_getNonProxyObj away method).bind
  intro method _
  split
  case isFalse => exact reachFrame_unknown _ _ _ _ _ _
  apply (reachFrame_getNonProxyObj away receiverSafe).bind
  intro receiver _
  split
  · exact reachFrame_pure _ _ _ _ _ (fun _ h => by cases h)
  · exact reachFrame_unknown _ _ _ _ _ _

theorem dispatch_frame {G r R cells A n} (away : Away r R A)
    (base : CallFramed G r R cells A (callFn n : Call World.probe)) :
    CallFramed G r R cells A (dispatch view n) := by
  intro callee this args hc ht ha
  have original := base callee this args hc ht ha
  cases n <;> cases callee <;> cases this <;> try exact original
  rename_i n a addr
  simp only [dispatch]
  split
  · subst a
    exact read_frame view away (safeVal_obj.mp hc) (safeVal_obj.mp ht)
  · exact original

theorem dispatch_le {n m : Nat} (le : n ≤ m) :
    Call.le (dispatch view n) (dispatch view m) := by
  intro callee this args
  have original := (mono (W := World.probe) n m le).call callee this args
  cases n with
  | zero => exact M.le_outOfFuel _
  | succ n =>
    cases m with
    | zero => omega
    | succ m =>
      cases callee <;> cases this <;> try exact original
      simp only [dispatch]
      split <;> first | exact M.le_refl _ | exact original

/-- A call at the root of an expression. Reuse ordinary subexpression
evaluation, getter dispatch, and argument order even in recursive use. -/
@[expose] def callSite {W : World} (call : Call W) (n : Nat) (env : Env) : Expr → M W Val
  | .call f args => directExprCall call (evalExpr n env f) (evalArgs n env args)
  | .callMethod o k args => do
    let base ← evalExpr n env o
    let key ← evalExpr n env k
    let callee ← getProp (callFn n) base key
    call callee base (← evalArgs n env args)
  | e => evalExpr (n + 1) env e

theorem callSite_stock {W : World} (n : Nat) (env : Env) (e : Expr) :
    callSite (W := W) (callFn n) n env e = evalExpr (n + 1) env e := by
  cases e <;> rfl

/-- Extend the final call or conversion of a top-level const initializer. -/
@[expose] def rhs {W : World} (call : Nat → Call W) : Nat → Env → Expr → M W Val
  | n + 1, env, .binary op a b => do
    let x ← evalExpr n env a
    applyBinary (call n) op x (← evalExpr n env b)
  | n + 1, env, e => callSite (call n) n env e
  | 0, env, e => evalExpr 0 env e

/-- A var initializer gets just the final call. Subexpressions, including
binary conversions, keep ordinary evaluation. -/
@[expose] def varRhs {W : World} (call : Nat → Call W) : Nat → Env → Expr → M W Val
  | 0, env, e => evalExpr 0 env e
  | n + 1, env, e => callSite (call n) n env e

@[expose] def step {W : World} (call : Nat → Call W) : Nat → Env → CoreJS.Stmt → M W Flow
  | n + 1, env, .decl .const name e => do
    initVar env name (← rhs call n env e)
    pure .normal
  | n + 1, env, .decl .var name e => do
    writeVar env name (← varRhs call n env e)
    pure .normal
  | n, env, stmt => execStmt n env stmt

/-- Propagate abrupt completion with the effects of the initializer,
without even looking up the write target. -/
theorem var_throw {W : World} {call : Nat → Call W} {n env e s v t}
    (stop : varRhs call n env e s = .throw v t) (x : CoreJS.Name) :
    step call (n+1) env (.decl .var x e) s = .throw v t := by
  simp only [step, M.bind_apply, stop]

theorem var_unknown {W : World} {call : Nat → Call W} {n env e s why t}
    (stop : varRhs call n env e s = .unknown why t) (x : CoreJS.Name) :
    step call (n+1) env (.decl .var x e) s = .unknown why t := by
  simp only [step, M.bind_apply, stop]

@[expose] def units {W : World} (call : Nat → Call W) (fuel : Nat) : List LinkedUnit → M W Unit
  | [] => pure ()
  | (id, stmt, env) :: rest => do
    let _ ← inRegion id (step call fuel env stmt)
    units call fuel rest

@[expose] def run {W : World} (call : Nat → Call W) (display : Display) (n : Nat) (p : Program) :
    Res W Unit :=
  (do units call n (unitsOf (← link p))) (initialState W p.regions display)

/-- Substituting the stock dispatcher recovers the ordinary evaluator at
every fuel, including throws, model stops and resource exhaustion. -/
theorem run_stock (W : World) (display : Display) (n : Nat) (p : Program) :
    run callFn display n p = runProgram W display n p := by
  have hr : rhs (W := W) callFn = evalExpr := by
    funext fuel env e
    cases fuel <;> cases e <;> rfl
  have hv : varRhs (W := W) callFn = evalExpr := by
    funext fuel env e
    cases fuel <;> first | rfl | exact callSite_stock _ _ _
  have hs : step (W := W) callFn = execStmt := by
    funext fuel env stmt
    cases fuel <;> cases stmt <;> try rfl
    case decl k x e =>
      cases k <;> simp only [step, hr, hv, execStmt]
  have hu : units (W := W) callFn n = runUnits n := by
    funext us
    induction us with
    | nil => rfl
    | cons u us ih =>
      obtain ⟨id, stmt, env⟩ := u
      simp only [units, runUnits, runUnit, hs, ih]
  simp only [run, hu, runProgram]

/-- The opt-in runner is paired: both programs get the same authenticated
view and final presentation. The second must come from physical readback. -/
def replay (n : Nat) (invoke : View plan tree → Nat → Call World.probe := dispatch) : Except String (Res World.probe Unit × Res World.probe Unit) := do
  let candidate ← GraphRealization.decode plan.input plan.final tree >>=
    (LinkedInput.installTemplates · plan.final.templates)
  let start := run (invoke view) plan.final.startupDisplay n
  return (start plan.initial.installed, start candidate)

theorem replay_installed (n : Nat) (invoke : View plan tree → Nat → Call World.probe := dispatch) :
    replay view n invoke =
      .ok (run (invoke view) plan.final.startupDisplay n plan.initial.installed,
           run (invoke view) plan.final.startupDisplay n plan.final.layout.installed) := by
  unfold replay
  rw [view.physical.installed]
  rfl
end EsmSplit.Approaches.Operations.LiveClosureSource

end

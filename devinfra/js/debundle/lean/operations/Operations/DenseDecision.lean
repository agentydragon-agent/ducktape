module

public import Operations.MachineSchedule
public import EsmSplit.CoreJS.DenseArraySpread
public import EsmSplit.CoreJS.ExchangeScript
public import EsmSplit.CoreJS.UnitMatch

public section

namespace EsmSplit.Approaches.Operations.DenseDecision

open CoreJS CoreJS.LinkedBehavior

/-- Argument lists count their empty tail. A spread also needs the final
iterator step. Keep the reached descriptor record, including its length. -/
inductive Arguments (s : State World.probe) (env : Env) : List Expr → List Val → Nat → Prop where
  | nil : Arguments s env [] [] 1
  | text {es vs n} (x : JSString) (tail : Arguments s env es vs n) :
      Arguments s env (.str x :: es) (.str x :: vs) (max 1 n + 1)
  | spread {x c a b o} (bound : env.vars.lookup x = some c)
      (live : s.cellAt c = some ⟨some (.obj a), b⟩) (found : s.objAt a = some o)
      (snapshot : DenseStringSnapshot o) (native : NativeArrayIteration s) :
      Arguments s env [.spreadArg (.var x)] (snapshot.texts.map Val.str) (snapshot.texts.length + 2)

/-- Each expression records its own depth and exact store. A discarded
array has the same allocation obligation as a published one. -/
inductive Value (s : State World.probe) (env : Env) : Expr → Val → State World.probe → Nat → Prop where
  | text (x : JSString) : Value s env (.str x) (.str x) s 1
  | number (x : Float) : Value s env (.num x) (.num x) s 1
  | array {es vs n a t} (args : Arguments s env es vs n) (made : alloc (arrayObject vs) s = .ok a t) :
      Value s env (.arr es) (.obj a) t (n+1)

inductive Step (s : State World.probe) : LinkedUnit → State World.probe → Nat → Prop where
  | declare {id env x e v t n c} (bound : env.vars.lookup x = some c)
      (value : Value {s with region := id+1} env e v t n) :
      Step s (id, .decl .const x e, env) {t.assign c v with region := 0} (n+1)
  | discard {id env es v t n} (value : Value {s with region := id+1} env (.arr es) v t n) :
      Step s (id, .expr (.arr es), env) {t with region := 0} (n+1)

inductive Trace : State World.probe → List LinkedUnit → State World.probe → Nat → Prop where
  | nil (s) : Trace s [] s 0
  | cons {s u t n us last m} (first : Step s u t n) (rest : Trace t us last m) :
      Trace s (u :: us) last (max n m)

private def texts? (s : State World.probe) (env : Env) :
    (es : List Expr) → Option ((vs : List Val) × (n : Nat) × PLift (Arguments s env es vs n))
  | [] => some ⟨[], 1, ⟨.nil⟩⟩
  | .str x :: es => do
    let ⟨vs, n, ⟨tail⟩⟩ ← texts? s env es
    return ⟨.str x :: vs, max 1 n + 1, ⟨.text x tail⟩⟩
  | _ => none

private def arguments? (s : State World.probe) (env : Env) (tables : List Addr) :
    (es : List Expr) → Option ((vs : List Val) × (n : Nat) × PLift (Arguments s env es vs n))
  | [.spreadArg (.var x)] => do
    let some c := (env.vars.lookup x).attach | none
    guard (tables.contains c.val)
    match live : s.cellAt c.val with
    | some ⟨some (.obj a), b⟩ =>
      let some o := (s.objAt a).attach | none
      let snapshot ← denseStringSnapshot? o.val
      let ⟨native⟩ ← nativeArrayIteration? s
      return ⟨snapshot.texts.map Val.str, snapshot.texts.length + 2,
        ⟨.spread c.property live o.property snapshot native⟩⟩
    | _ => none
  | es => texts? s env es

private def value? (s : State World.probe) (env : Env) (tables : List Addr) :
    (e : Expr) → Option ((v : Val) × (t : State World.probe) × (n : Nat) × PLift (Value s env e v t n))
  | .str x => some ⟨_, _, _, ⟨.text x⟩⟩
  | .num x => some ⟨_, _, _, ⟨.number x⟩⟩
  | .arr es => do
    let ⟨vs, n, ⟨args⟩⟩ ← arguments? s env tables es
    match made : alloc (arrayObject vs) s with
    | .ok a t => return ⟨.obj a, t, n+1, ⟨.array args made⟩⟩
    | _ => none
  | _ => none

private def step? (s : State World.probe) (tables : List Addr) :
    (u : LinkedUnit) → Option ((t : State World.probe) × (n : Nat) × List Addr × PLift (Step s u t n))
  | (id, .decl .const x e, env) => do
    let some c := (env.vars.lookup x).attach | none
    guard (c.val.region == id+1 && (s.cellAt c.val).isSome)
    let ⟨v, t, n, ⟨value⟩⟩ ← value? {s with region := id+1} env tables e
    let next := match e with
      | .arr es => if es.all (· matches .str _) then c.val :: tables else tables
      | _ => tables
    return ⟨{t.assign c.val v with region := 0}, n+1, next, ⟨.declare c.property value⟩⟩
  | (id, .expr (.arr es), env) => do
    let ⟨_, t, n, ⟨value⟩⟩ ← value? {s with region := id+1} env [] (.arr es)
    return ⟨{t with region := 0}, n+1, tables, ⟨.discard value⟩⟩
  | _ => none

private def trace? (s : State World.probe) (tables : List Addr) :
    (us : List LinkedUnit) → Option ((t : State World.probe) × (n : Nat) × PLift (Trace s us t n))
  | [] => some ⟨s, 0, ⟨.nil s⟩⟩
  | u :: us => do
    guard (u.id+1 < s.heap.size && u.id+1 < s.cells.size)
    let ⟨mid, n, next, ⟨first⟩⟩ ← step? s tables u
    let ⟨last, m, ⟨rest⟩⟩ ← trace? mid next us
    return ⟨last, max n m, ⟨.cons first rest⟩⟩

private def copy (u : LinkedUnit) : Bool :=
  u.stmt matches .decl .const _ (.arr [.spreadArg (.var _)])

/-- Both traces start from the actual common link state. Only the audit
interprets their shared depth as a recursive evaluator bound. -/
inductive Checked (ps : List HostPromise) (p q : Program) : Prop where
  | mk (work : MachineFamily.Prepared p q) (offered : HostPromise.nativeArrayIteration ∈ ps)
      (ready : work.pair.before.ready = work.pair.after.ready) {last n}
      (left : Trace work.pair.before.ready work.rows.before.full last n)
      (right : Trace work.pair.before.ready work.rows.after.full last n) : Checked ps p q

/-- A single swap of a native copy across a local declaration or discarded
literal array. All rows are active, so the script selects the same pair
before and after flattening. Matching the unprojected units checks the
captured supplier as well as the declaration destinations. The producer
must already be a literal table on both sides. -/
def check? (ps : List HostPromise) (work : MachineFamily.Prepared p q) (plan : Option (List Nat)) :
    Option (PLift (Checked ps p q)) := do
  let some [index] := plan | none
  let .isTrue offered := (inferInstance : Decidable (HostPromise.nativeArrayIteration ∈ ps)) | none
  let ⟨ready⟩ ← work.initial
  let us := work.rows.before.full
  let vs := work.rows.after.full
  guard (us.all (fun u => !u.stmt.inert) && vs.all (fun u => !u.stmt.inert))
  let pos ← ExchangeScript.position? us index
  guard (copy pos.left != copy pos.right && pos.left.id != pos.right.id)
  let _ ← sameUnits? (pos.pre ++ pos.right :: pos.left :: pos.tail) vs
  let start := work.pair.before.ready
  let _ ← nativeArrayIteration? start
  let ⟨t, n, ⟨left⟩⟩ ← trace? start [] us
  let ⟨u, m, ⟨right⟩⟩ ← trace? start [] vs
  let .isTrue depth := (inferInstance : Decidable (n = m)) | none
  let ⟨same⟩ ← StateMatch.probe t u
  return ⟨.mk work offered ready left (by rw [same, depth]; exact right)⟩

end EsmSplit.Approaches.Operations.DenseDecision

end

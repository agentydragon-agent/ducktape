module

public import Operations.MachineDeclaration
import EsmSplit.CoreJS.LinkWorld
import Operations.MachineClosureStep
import Operations.MachineRead
import Operations.MachineReadBudget
import Operations.OrderedExecution

public section

namespace EsmSplit.Approaches.Operations.MachinePlainObject

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineProjection

variable {s t : State World.probe} {a : Addr}

/-- A non-root [[DefineOwnProperty]] write is independent of host sealing
and of the root's absent-key promises. -/
theorem defineOwn_link {key : PropertyKey} {desc : Desc} (localAddr : a.region ≠ 0)
    (ok : defineOwn a key desc s = .ok () t) (w : World) (d : Display) :
    defineOwn a key desc (linkState w d s) = .ok () (linkState w d t) := by
  unfold defineOwn defineOwnWith at ok ⊢
  obtain ⟨o, u, got, rest⟩ := bind_ok ok
  obtain ⟨found, plain, eq⟩ := getNonProxyObj_ok got
  subst u
  have hit : (linkState w d s).objAt a = some o := found
  have linked : getNonProxyObj a (linkState w d s) = .ok o (linkState w d s) := by
    simp [getNonProxyObj, hit, plain]
  simp only [M.bind_apply, linked]
  split at rest <;> rename_i h
  · cases rest
  rw [ite_eq_right h]
  split at rest <;> rename_i h
  · cases rest
  rw [ite_eq_right h]
  split at rest <;> rename_i h
  · cases rest
  rw [ite_eq_right h]
  obtain ⟨p, u, applied, written⟩ := bind_ok rest
  cases result : applyDesc (o.props.lookup key) desc with
  | error err => rw [result] at applied; cases err <;> cases applied
  | ok value =>
    rw [result] at applied
    cases applied
    cases p with
    | none => cases written
    | some prop =>
      obtain ⟨_, modified⟩ := writeObj_ok written
      cases modified
      simp only [lift, pure_bind, writeObj, World.sealedBy_of_region localAddr,
        State.rootWriteViolation_of_region localAddr]
      rfl

/-- CreateDataPropertyOrThrow (#sec-createdatapropertyorthrow). -/
theorem createData_link {key : PropertyKey} {v : Val} (localAddr : a.region ≠ 0)
    (ok : createData a key v s = .ok () t) (w : World) (d : Display) :
    createData a key v (linkState w d s) = .ok () (linkState w d t) :=
  defineOwn_link (desc :=
    {value := some v, writable := some true, enumerable := some true, configurable := some true}) localAddr ok w d

/-- PropertyDefinitionEvaluation (#sec-runtime-semantics-propertydefinitionevaluation).
Evaluate the name and convert it before evaluating the value. Entering,
converting, creating the property and resuming cost four additional ticks. -/
theorem field {w : World} {s r u t : State w} {key : PropertyKey} {name e : Expr} {raw v : Val}
    {i j : Nat} {env : Env}
    (read : ∀ k n, Machine.run (n+i) (.expr env name, k) s = Machine.run n (.ret (.val raw), k) r)
    (converted : toKey raw r = .ok key r)
    (rhs : ∀ k n, Machine.run (n+j) (.expr env e, k) r = Machine.run n (.ret (.val v), k) u)
    (put : createData a key v u = .ok () t)
    (ps : List PropDef) (k : List Frame) (n : Nat) :
    Machine.run (n+(i+j+4)) (.props env a (.init name e :: ps), k) s =
      Machine.run n (.props env a ps, k) t := by
  let rest := Frame.propsRest env a ps :: k
  rw [show n+(i+j+4) = n+2+j+1+i+1 by omega]
  change Machine.run (n+2+j+1+i) (.expr env name, .propKey env a (.init name e) :: rest) s = _
  rw [read]
  change ((Next.over rest <$> guarded (do
    let key ← toKey raw
    pure (.expr env e, [.propValue a key]))) >>= Machine.run (n+2+j)) r = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, converted]
  change Machine.run (n+2+j) (.expr env e, .propValue a key :: rest) r = _
  rw [rhs]
  change ((Next.over rest <$> guarded (do createData a key v; give .unit)) >>=
    Machine.run (n+1)) u = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, put]
  rfl

/-- Object Initializer (#sec-object-initializer). Allocation costs one tick;
finishing the fields and returning the object cost two. The field run
supplies its own effects, final state and cost. -/
theorem objectRun {w : World} {s u t : State w} {env : Env} {ps : List PropDef} {cost : Nat}
    (made : alloc {proto := some objectProto, props := []} s = .ok a u)
    (fields : ∀ k n, Machine.run (n+cost) (.props env a ps, k) u =
      Machine.run n (.props env a [], k) t)
    (k : List Frame) (n : Nat) :
    Machine.run (n+(cost+3)) (.expr env (.obj ps), k) s =
      Machine.run n (.ret (.val (.obj a)), k) t := by
  rw [show n+(cost+3) = n+2+cost+1 by omega]
  change ((Next.over k <$> guarded (do
    let a ← alloc {proto := some objectProto, props := []}
    pure (.props env a ps, [.objectDone a]))) >>= Machine.run (n+2+cost)) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, made]
  exact fields (.objectDone a :: k) (n+2)

/-- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
for dense arrays without spread. The machine builds the array from the
returned values in the final element state. Entering the array expression
and resuming its frame consume one tick each. -/
theorem arrayExpression {w : World} {s r t : State w} {env : Env} {es : List Expr}
    {vs : List Val} {cost : Nat} (args : OrderedMachine.Arguments s env es vs r cost)
    (made : alloc (arrayObject vs) r = .ok a t) (k : List Frame) (n : Nat) :
    Machine.run (n+(cost+2)) (.expr env (.arr es), k) s =
      Machine.run n (.ret (.val (.obj a)), k) t := by
  rw [show n+(cost+2) = n+1+cost+1 by omega]
  change Machine.run (n+1+cost) (.args env es, .arrayDone :: k) s = _
  rw [args _ _, Nat.add_sub_cancel]
  have finish (values : List Val) (ok : alloc (arrayObject values) r = .ok a t) :
      ((Next.over k <$> guarded (do give (.val (.obj (← alloc (arrayObject values)))))) >>=
        Machine.run n) r = Machine.run n (.ret (.val (.obj a)), k) t := by
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, ok]
    rfl
  match vs with
  | [] | [_] | _ :: _ :: _ => exact finish _ made

private structure Elements (s : State World.probe) (env : Env) (es : List Expr) where
  cost : Nat
  values : List Val
  next : State World.probe
  run : ∀ w d, OrderedMachine.Arguments (linkState w d s) env es values (linkState w d next) cost

mutual
private def initializer? (s : State World.probe) (env : Env) :
    (e : Expr) → Option (MachineDeclaration.Initializer s env e)
  | .obj ps => do
    let obj : Obj := {proto := some objectProto, props := []}
    match made : alloc obj s with
    | .ok a u =>
      if localAddr : a.region ≠ 0 then
        let ⟨cost, t, fields⟩ ← fields? env a localAddr u ps
        return ⟨cost+3, .obj a, t, fun w d => objectRun (alloc_from_probe made w d) (fields w d)⟩
      else none
    | _ => none
  | .arr es => do
    let elems ← elements? s env es
    match made : alloc (arrayObject elems.values) elems.next with
    | .ok a t =>
      return ⟨elems.cost+2, .obj a, t, fun w d =>
        arrayExpression (elems.run w d) (alloc_from_probe made w d)⟩
    | _ => none
  | .func f => MachineClosureStep.initializer? s env f
  | .get base index => do
    let receiver ← initializer? s env base
    let field ← ownMember? (fun _ => True) receiver.next receiver.value index
    return ⟨receiver.cost + 4, field.value, receiver.next, fun w d =>
      memberRun (receiver.run w d) (Reads.literal field.literal)
        (field.get _ fun _ _ => rfl)⟩
  | e => MachineReadBudget.initializer? s env e

private def elements? (s : State World.probe) (env : Env) :
    (es : List Expr) → Option (Elements s env es)
  | [] => some ⟨1, [], s, fun _ _ => OrderedMachine.Arguments.nil⟩
  | e :: es => do
    if plain : e.argument.1 = false then
      let head ← initializer? s env e
      let tail ← elements? head.next env es
      return ⟨tail.cost + head.cost + 3, head.value :: tail.values, tail.next, fun w d =>
        OrderedMachine.Arguments.cons plain (head.run w d) (tail.run w d)⟩
    else none

private def fields? (env : Env) (a : Addr) (localAddr : a.region ≠ 0) (s : State World.probe) :
    (ps : List PropDef) → Option (Σ cost : Nat, {t // ∀ w d k n,
      Machine.run (n+cost) (.props env a ps, k) (linkState w d s) =
        Machine.run n (.props env a [], k) (linkState w d t)})
  | [] => some ⟨0, s, fun _ _ _ _ => rfl⟩
  | .init name e :: ps => do
    let read ← MachineReadBudget.initializer? s env name
    let ⟨key, converted⟩ ← stringKey? read.next read.value
    let rhs ← initializer? read.next env e
    match put : createData a (.str key) rhs.value rhs.next with
    | .ok () u =>
      let ⟨cost, t, rest⟩ ← fields? env a localAddr u ps
      return ⟨cost+(read.cost+rhs.cost+4), t, by
        intro w d k n
        rw [← Nat.add_assoc, field (read.run w d) (converted _) (rhs.run w d)
          (createData_link localAddr put w d), rest]⟩
    | _ => none
  | _ => none
end

/-- Dense arrays and own data definitions with computed String keys.
Elements and fields share the same recursive initializer check. Spread
requires separate iterator evidence. Only the colon-form prototype setter
lowers to `.proto`; a computed "__proto__" is an own data property. -/
def budget? (s : State World.probe) :
    (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.arr es), env) =>
    MachineDeclaration.fromInitializer? s id env kind x (.arr es) fun active => initializer? active env (.arr es)
  | (id, .decl kind x (.obj ps), env) =>
    MachineDeclaration.fromInitializer? s id env kind x (.obj ps) fun active => initializer? active env (.obj ps)
  | (id, .decl kind x (.get base index), env) =>
    MachineDeclaration.fromInitializer? s id env kind x (.get base index) fun active =>
      initializer? active env (.get base index)
  | _ => none

end EsmSplit.Approaches.Operations.MachinePlainObject

end

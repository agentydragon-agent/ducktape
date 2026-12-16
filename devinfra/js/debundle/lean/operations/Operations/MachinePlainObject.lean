module

public import Operations.MachineDeclaration
import EsmSplit.CoreJS.LinkWorld
import Operations.MachineClosureStep
import Operations.MachineRead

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
Entering, reading and converting the key cost three ticks; creating the
property and resuming the remaining definitions cost two more. -/
private theorem field {w : World} {s u t : State w} {key : String} {e : Expr} {v : Val}
    {cost : Nat} {env : Env}
    (rhs : ∀ k n, Machine.run (n+cost) (.expr env e, k) s = Machine.run n (.ret (.val v), k) u)
    (put : createData a (.str key) v u = .ok () t)
    (ps : List PropDef) (k : List Frame) (n : Nat) :
    Machine.run (n+(cost+5)) (.props env a (.init (.str key) e :: ps), k) s =
      Machine.run n (.props env a ps, k) t := by
  let rest := Frame.propsRest env a ps :: k
  rw [show n+(cost+5) = n+2+cost+3 by omega]
  change Machine.run (n+2+cost) (.expr env e, .propValue a (.str key) :: rest) s = _
  rw [rhs]
  change ((Next.over rest <$> guarded (do createData a (.str key) v; give .unit)) >>=
    Machine.run (n+1)) u = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, put]
  rfl

mutual
/-- Object Initializer (#sec-object-initializer). Allocate before the fields;
finish the list and return the object after the last write. -/
private def initializer? (s : State World.probe) (env : Env) :
    (e : Expr) → Option (MachineDeclaration.Initializer s env e)
  | .obj ps => do
    let obj : Obj := {proto := some objectProto, props := []}
    match made : alloc obj s with
    | .ok a u =>
      if localAddr : a.region ≠ 0 then
        let ⟨cost, t, fields⟩ ← fields? env a localAddr u ps
        return ⟨cost+3, .obj a, t, by
          intro w d k n
          have build := alloc_from_probe made w d
          rw [show n+(cost+3) = n+2+cost+1 by omega]
          change ((Next.over k <$> guarded (do
            let a ← alloc obj
            pure (.props env a ps, [.objectDone a]))) >>= Machine.run (n+2+cost))
              (linkState w d s) = _
          simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, build]
          exact fields w d (.objectDone a :: k) (n+2)⟩
      else none
    | _ => none
  | .func f => MachineClosureStep.initializer? s env f
  | .unary op arg => do
    let some operand := arg.literalValue?.attach | none
    let ⟨v, step⟩ ← unary? s op operand.val
    return ⟨1+2, v, s, fun _ _ => step (Reads.literal operand.property)⟩
  | e => do
    let some v := e.literalValue?.attach | none
    return ⟨1, v.val, s, fun _ _ => Reads.literal v.property⟩

private def fields? (env : Env) (a : Addr) (localAddr : a.region ≠ 0) (s : State World.probe) :
    (ps : List PropDef) → Option (Σ cost : Nat, {t // ∀ w d k n,
      Machine.run (n+cost) (.props env a ps, k) (linkState w d s) =
        Machine.run n (.props env a [], k) (linkState w d t)})
  | [] => some ⟨0, s, fun _ _ _ _ => rfl⟩
  | .init (.str (.text key)) e :: ps => do
    guard (key != "__proto__")
    let rhs ← initializer? s env e
    match put : createData a (.str key) rhs.value rhs.next with
    | .ok () u =>
      let ⟨cost, t, rest⟩ ← fields? env a localAddr u ps
      return ⟨cost+(rhs.cost+5), t, by
        intro w d k n
        rw [← Nat.add_assoc, field (rhs.run w d) (createData_link localAddr put w d), rest]⟩
    | _ => none
  | _ => none
end

/-- Plain object declarations with text keys, literals, direct unary
operations on literals, functions or nested objects. Methods, accessors
and prototype setters are excluded. -/
def budget? (s : State World.probe) :
    (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.obj ps), env) =>
    MachineDeclaration.fromInitializer? s id env kind x (.obj ps) fun active => initializer? active env (.obj ps)
  | _ => none

end EsmSplit.Approaches.Operations.MachinePlainObject

end

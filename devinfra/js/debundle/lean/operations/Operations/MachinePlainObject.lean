module

public import Operations.MachineDeclaration
import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachinePlainObject

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineProjection

variable {s t : State World.probe} {a : Addr}

/-- CreateDataPropertyOrThrow (#sec-createdatapropertyorthrow) on a non-root
object. Neither host sealing nor the root's absent-key promises guard it. -/
theorem createData_link {key : PropertyKey} {v : Val} (localAddr : a.region ≠ 0)
    (ok : createData a key v s = .ok () t) (w : World) (d : Display) :
    createData a key v (linkState w d s) = .ok () (linkState w d t) := by
  unfold createData defineOwn defineOwnWith at ok ⊢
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
  cases desc : applyDesc (o.props.lookup key)
      {value := some v, writable := some true, enumerable := some true, configurable := some true} with
  | error err => rw [desc] at applied; cases err <;> cases applied
  | ok value =>
    rw [desc] at applied
    cases applied
    cases p with
    | none => cases written
    | some prop =>
      obtain ⟨_, modified⟩ := writeObj_ok written
      cases modified
      simp only [lift, pure_bind, writeObj, World.sealedBy_of_region localAddr,
        State.rootWriteViolation_of_region localAddr]
      rfl

/-- PropertyDefinitionEvaluation (#sec-runtime-semantics-propertydefinitionevaluation).
One field enters the key, reads it, converts it, reads the value, creates
the data property, then resumes the remaining definitions. -/
private theorem field {w : World} {s t : State w} {key : String} {e : Expr} {v : Val}
    (lit : e.literalValue? = some v) (put : createData a (.str key) v s = .ok () t)
    (env : Env) (ps : List PropDef) (k : List Frame) (n : Nat) :
    Machine.run (n+6) (.props env a (.init (.str key) e :: ps), k) s =
      Machine.run n (.props env a ps, k) t := by
  let rest := Frame.propsRest env a ps :: k
  change Machine.run (n+2+1) (.expr env e, .propValue a (.str key) :: rest) s = _
  rw [Reads.literal lit _ (n+2)]
  change ((Next.over rest <$> guarded (do createData a (.str key) v; give .unit)) >>=
    Machine.run (n+1)) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, put]
  rfl

private def fields? (a : Addr) (localAddr : a.region ≠ 0) (s : State World.probe) :
    (ps : List PropDef) → Option {t // ∀ w d env k n,
      Machine.run (n + 6 * ps.length) (.props env a ps, k) (linkState w d s) =
        Machine.run n (.props env a [], k) (linkState w d t)}
  | [] => some ⟨s, fun _ _ _ _ _ => rfl⟩
  | .init (.str (.text key)) e :: ps => do
    guard (key != "__proto__")
    let some v := e.literalValue?.attach | none
    match put : createData a (.str key) v.val s with
    | .ok () u =>
      let ⟨t, rest⟩ ← fields? a localAddr u ps
      return ⟨t, by
        intro w d env k n
        rw [List.length_cons, Nat.mul_succ, ← Nat.add_assoc,
          field v.property (createData_link localAddr put w d), rest]⟩
    | _ => none
  | _ => none

/-- Object Initializer (#sec-object-initializer). The modeled subset admits
string keys and primitive literal values, excluding prototype setters.
Allocate once, process in source order, finish the list and return the object. -/
def budget? (s : State World.probe) :
    (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.obj ps), env) => do
    let start := {s with region := id+1}
    let obj : Obj := {proto := some objectProto, props := []}
    match made : alloc obj start with
    | .ok a u =>
      have localAddr : a.region ≠ 0 := by rw [alloc_region made]; exact Nat.succ_ne_zero id
      let ⟨t, fields⟩ ← fields? a localAddr u ps
      MachineDeclaration.budget? s id env kind x (.obj ps) (6 * ps.length + 3) (.obj a) t (by
        intro w d k n
        have build : alloc obj (linkState w d start) = .ok a (linkState w d u) := by
          simp only [alloc, linkState] at made ⊢
          split at made
          · cases made
            rfl
          · cases made
        rw [show n+(6*ps.length+3) = n+2+6*ps.length+1 by omega]
        change ((Next.over k <$> guarded (do
          let a ← alloc obj
          pure (.props env a ps, [.objectDone a]))) >>= Machine.run (n+2+6*ps.length))
            (linkState w d start) = _
        simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, build]
        exact fields w d env (.objectDone a :: k) (n+2))
    | _ => none
  | _ => none

end EsmSplit.Approaches.Operations.MachinePlainObject

end

module

public import Operations.MachineUniform
public import EsmSplit.CoreJS.DataTotal
import Operations.MachinePlainObject
import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachineReachedRecord

open CoreJS CoreJS.Machine MachineUniform MachineProjection

variable {w : World} {env : Env} {s u : State w}

/-- Completing an operand may append to the active rows, but the next
field still has both rows. Observe the run with an empty continuation. -/
private theorem sizedAfter {cost : Nat} {e : Expr} {v : Val} (size : Sized s)
    (keep : Extends s u) (run : ∀ k n, Machine.run (n+cost) (.expr env e, k) s =
      Machine.run n (.ret (.val v), k) u) : Sized u := by
  have ok : Machine.run (1+cost) (.expr env e, []) s = .ok (.val v) u := run [] 1
  obtain ⟨heap, cells⟩ := (((Extent.all _).run _).of_ok ok).regions
  simpa [Sized, keep.region, heap, cells] using size

/-- The receiver is absent from the original heap. Each definition may
modify it while preserving every object and binding present on entry. -/
def Fields (env : Env) (ps : List PropDef) (keys : List String) : Prop :=
  ∀ {w : World} {base s : State w} {a : Addr}, base.objAt a = none → Extends base s →
    Sized s → Fresh s a keys → ∃ (cost : Nat) (t : State w), Extends base t ∧
      ∀ k n, Machine.run (n+cost) (.props env a ps, k) s = Machine.run n (.props env a [], k) t

/-- [PropertyDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-propertydefinitionevaluation)
for distinct literal keys converted to strings. A nested initializer
preserves the receiver it found on entry, including earlier fields. -/
theorem Fields.init {name e : Expr} {raw : Val} {key : String} {ps : List PropDef} {keys : List String}
    (lit : name.literalValue? = some raw)
    (converted : ∀ {w : World} (t : State w), toKey raw t = .ok (.str key) t)
    (rhs : ∀ {w : World} (t : State w), Sized t → Produces t env e)
    (distinct : key ∉ keys) (tail : Fields env ps keys) :
    Fields env (.init name e :: ps) (key :: keys) := by
  intro w base s a absent before size fresh
  obtain ⟨j, v, u, keep, run⟩ := rhs s size
  have same : u.objAt a = s.objAt a := by
    obtain ⟨o, found, _⟩ := fresh
    exact (keep.objs a o found).trans found.symm
  obtain ⟨r, put, sized, _, _, next⟩ :=
    createData_fresh (v := v) (fresh.of_eq same) distinct (sizedAfter size keep run)
  have stable := defineOwn_keeps a (.str key) (dataDesc v) (before.trans keep) absent
  change (createData a (.str key) v u).Keeps base at stable
  rw [put] at stable
  obtain ⟨cost, t, endState, rest⟩ := tail absent (s := r) stable sized next
  refine ⟨cost+(1+j+4), t, endState, ?_⟩
  intro k n
  rw [← Nat.add_assoc, MachinePlainObject.field (Reads.literal lit) (converted _) run put, rest]

/-- [Object Initializer](https://tc39.es/ecma262/#sec-object-initializer).
Allocate before evaluating fields. The new address is outside the heap
observed by the peer, even when the prefix allocated in this region. -/
theorem record {ps : List PropDef} {keys : List String} (fields : Fields env ps keys)
    (size : Sized s) : Produces s env (.obj ps) := by
  obtain ⟨a, u, made, sized, _⟩ :=
    total_alloc {proto := some objectProto, props := []} s size
  obtain ⟨absent, keep⟩ := alloc_ok made
  have fresh : Fresh u a keys :=
    ⟨_, alloc_objAt made, rfl, rfl, rfl, rfl, (alloc_region made).symm ▸ size.2.2, fun _ _ => rfl⟩
  obtain ⟨cost, t, stable, run⟩ := fields absent keep sized fresh
  exact ⟨cost+3, .obj a, t, stable, MachinePlainObject.objectRun made run⟩

abbrev Element (env : Env) (e : Expr) :=
  ∀ {w : World} (t : State w), Sized t → Produces t env e

private def fields? (ready : State World.probe)
    (element : (e : Expr) → Option (PLift (Element env e))) :
    (ps : List PropDef) → Option {keys : List String // Fields env ps keys}
  | [] => some ⟨[], fun _ keep _ _ => ⟨0, _, keep, fun _ _ => rfl⟩⟩
  | .init name e :: ps => do
    let some raw := name.literalValue?.attach | none
    let ⟨key, converted⟩ ← stringKey? ready raw.val
    let ⟨rhs⟩ ← element e
    let ⟨keys, tail⟩ ← fields? ready element ps
    if distinct : key ∉ keys then
      return ⟨key :: keys, Fields.init raw.property converted rhs distinct tail⟩
    else none
  | _ => none

/-- Admit only data definitions; prototype setters, accessors and spreads
need different effects. The caller supplies the field value semantics. -/
def check? (ready : State World.probe)
    (element : (e : Expr) → Option (PLift (Element env e))) (ps : List PropDef) :
    Option (PLift (Element env (.obj ps))) := do
  let ⟨_, fields⟩ ← fields? ready element ps
  return ⟨fun _ size => record fields size⟩

def simple? (env : Env) : (e : Expr) → Option (PLift (Element env e))
  | .func _ => some ⟨fun _ size => closure size⟩
  | e => do
    let some v := e.literalValue?.attach | none
    return ⟨fun s _ => ⟨1, v.val, s, Extends.refl s, Reads.literal v.property⟩⟩

end EsmSplit.Approaches.Operations.MachineReachedRecord

end

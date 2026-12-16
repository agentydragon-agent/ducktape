module

import Operations.MachinePlainObject
import Operations.MachineReadBudget
import Operations.MachineRead
public import EsmSplit.CoreJS.DataTotal
public import Operations.MachineUniform
public import Operations.OrderedExecution

public section

namespace EsmSplit.Approaches.Operations.MachineReachedInitializer

open CoreJS CoreJS.Machine MachineUniform OrderedMachine

variable {w : World} {s t : State w} {env : Env} {e : Expr} {es : List Expr}
  {P : (w : World) → State w → Prop} {peer : Nat}

/-- After the peer and any earlier elements, every existing binding outside
the peer's region retains its reached value. New bindings are allowed. -/
abbrev Inputs (P : (w : World) → State w → Prop) (peer : Nat) (t : State w) :=
  ∃ s : State w, P w s ∧ ∀ c : Addr, c.region ≠ peer+1 → ∀ b,
    s.cellAt c = some b → t.cellAt c = some b

theorem Inputs.extend (h : Inputs P peer s) (keep : Extends s t) : Inputs P peer t := by
  obtain ⟨base, reached, same⟩ := h
  exact ⟨base, reached, fun c away b hit => keep.cells c b (same c away b hit)⟩

structure Element (P : (w : World) → State w → Prop) (peer : Nat) (env : Env) (e : Expr) : Prop where
  frame : ∀ w r, MachineRegion.Operand w r (fun c => c.region ≠ peer+1) env e
  run : ∀ {w} {s : State w}, Inputs P peer s → Sized s → Produces s env e

structure Elements (P : (w : World) → State w → Prop) (peer : Nat) (env : Env) (es : List Expr) : Prop where
  frame : ∀ w r, MachineRegion.Elements w r (fun c => c.region ≠ peer+1) env es
  run : ∀ {w} {s : State w}, Inputs P peer s → Sized s →
    ∃ cost vs t, Extends s t ∧ Sized t ∧ Arguments s env es vs t cost

/-- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
without spread or elisions. Evaluate each element in the state left by its
predecessor, including fresh function objects and named self bindings. -/
theorem Elements.cons (plain : e.argument.1 = false)
    (head : Element P peer env e) (tail : Elements P peer env es) : Elements P peer env (e :: es) := by
  refine ⟨fun w r => MachineRegion.Elements.cons plain (head.frame w r) (tail.frame w r), ?_⟩
  intro w s inputs size
  obtain ⟨i, v, u, first, run⟩ := head.run inputs size
  obtain ⟨j, vs, t, rest, rows, args⟩ := tail.run (inputs.extend first) (sizedAfter size first run)
  exact ⟨j+i+3, v :: vs, t, first.trans rest, rows, Arguments.cons plain run args⟩

/-- The machine combines [ArrayCreate](https://tc39.es/ecma262/#sec-arraycreate)
and the ordinary data properties in one allocation after the last element.
Its address and contents can depend on the successful prefix. -/
theorem Elements.array (xs : Elements P peer env es) : Element P peer env (.arr es) := by
  refine ⟨fun w r => MachineRegion.Operand.array (xs.frame w r) none, ?_⟩
  intro w s inputs size
  obtain ⟨cost, vs, u, keep, rows, args⟩ := xs.run inputs size
  obtain ⟨a, t, made, _⟩ := total_alloc (arrayObject vs) u rows
  exact ⟨cost+2, .obj a, t, keep.trans (alloc_ok made).2, MachinePlainObject.arrayExpression args made⟩

/-- The receiver is absent from the original heap. Each definition may
modify it while preserving every object and binding present on entry. -/
structure Fields (P : (w : World) → State w → Prop) (peer : Nat) (env : Env)
    (ps : List PropDef) (keys : List String) : Prop where
  frame : ∀ w r, MachineRegion.Fields w r (fun c => c.region ≠ peer+1) env ps
  run : ∀ {w : World} {base s : State w} {a : Addr}, Inputs P peer base →
    base.objAt a = none → Extends base s →
    Sized s → Fresh s a keys → ∃ (cost : Nat) (t : State w), Extends base t ∧
      ∀ k n, Machine.run (n+cost) (.props env a ps, k) s = Machine.run n (.props env a [], k) t

/-- [PropertyDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-propertydefinitionevaluation)
for distinct literal keys converted to strings. A nested initializer
preserves the receiver it found on entry, including earlier fields. -/
theorem Fields.init {name e : Expr} {raw : Val} {key : String} {ps : List PropDef} {keys : List String}
    (lit : name.literalValue? = some raw)
    (converted : ∀ {w : World} (t : State w), toKey raw t = .ok (.str key) t)
    (rhs : Element P peer env e)
    (distinct : key ∉ keys) (tail : Fields P peer env ps keys) :
    Fields P peer env (.init name e :: ps) (key :: keys) := by
  refine ⟨fun w r => MachineRegion.Fields.init (MachineRegion.Operand.literal lit)
    (rhs.frame w r) (tail.frame w r), ?_⟩
  intro w base s a inputs absent before size fresh
  obtain ⟨j, v, u, keep, run⟩ := rhs.run (inputs.extend before) size
  have same : u.objAt a = s.objAt a := by
    obtain ⟨o, found, _⟩ := fresh
    exact (keep.objs a o found).trans found.symm
  obtain ⟨r, put, sized, _, _, next⟩ :=
    createData_fresh (v := v) (fresh.of_eq same) distinct (sizedAfter size keep run)
  have stable := defineOwn_keeps a (.str key) (dataDesc v) (before.trans keep) absent
  change (createData a (.str key) v u).Keeps base at stable
  rw [put] at stable
  obtain ⟨cost, t, endState, rest⟩ := tail.run (s := r) inputs absent stable sized next
  refine ⟨cost+(1+j+4), t, endState, ?_⟩
  intro k n
  rw [← Nat.add_assoc, MachinePlainObject.field (MachineProjection.Reads.literal lit) (converted _) run put, rest]

/-- [Object Initializer](https://tc39.es/ecma262/#sec-object-initializer).
Allocate before evaluating fields. The new address is outside the heap
observed by the peer, even when the prefix allocated in this region. -/
theorem record {ps : List PropDef} {keys : List String} (fields : Fields P peer env ps keys) :
    Element P peer env (.obj ps) := by
  refine ⟨fun w r => MachineRegion.Operand.record (fields.frame w r), ?_⟩
  intro w s inputs size
  obtain ⟨a, u, made, sized, _⟩ :=
    total_alloc {proto := some objectProto, props := []} s size
  obtain ⟨absent, keep⟩ := alloc_ok made
  have fresh : Fresh u a keys :=
    ⟨_, alloc_objAt made, rfl, rfl, rfl, rfl, (alloc_region made).symm ▸ size.2.2, fun _ _ => rfl⟩
  obtain ⟨cost, t, stable, run⟩ := fields.run inputs absent keep sized fresh
  exact ⟨cost+3, .obj a, t, stable, MachinePlainObject.objectRun made run⟩

/-- [ClassDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-classdefinitionevaluation)
for a base class with no elements. Only the fresh prototype, constructor
and optional inner binding are written; the constructor body is deferred. -/
theorem emptyClass (name : DisplayName) (self : Bool) (ctor : Func) :
    Element P peer env (.cls name self ctor []) := by
  refine ⟨fun _ _ => MachineRegion.Operand.baseClass name self ctor rfl rfl, ?_⟩
  intro w s _ size
  obtain ⟨inner, u, scope, rows, found⟩ := total_selfScope env self name.spelling s size
  have keep := selfScope_keeps env self name.spelling (Extends.refl s)
  rw [scope] at keep
  have start : Total (Sized (W := w)) (baseClassStart inner name ctor []) := by
    unfold baseClassStart
    exact (total_alloc _).bind fun _ _ => (total_alloc _).bind fun _ _ =>
      (total_initializeObj _ _).bind fun _ _ => total_pure _ _
  obtain ⟨⟨proto, c, closed⟩, t, made, sized, _⟩ := start u rows
  have fresh : s.objAt c = none ∧ Extends s t := by
    unfold baseClassStart at made
    obtain ⟨p, a, hp, rest⟩ := bind_ok made
    obtain ⟨q, b, hq, rest⟩ := bind_ok rest
    obtain ⟨_, d, link, result⟩ := bind_ok rest
    have first := keep.trans (alloc_ok hp).2
    have last := initializeObj_keeps p (fun o =>
      {o with props := [("constructor", .data (.obj q) true false true)]}) (first.trans (alloc_ok hq).2) (keep.fresh (alloc_ok hp).1)
    rw [link] at last
    cases result
    exact ⟨first.fresh (alloc_ok hq).1, last⟩
  let install := fun o : Obj => {o with code := some (.closure ctor closed [])}
  obtain ⟨_, v, write, rows', _⟩ := total_modifyObj c install t sized
  have saved := modifyObj_keeps c install fresh.2 fresh.1
  rw [write] at saved
  obtain ⟨_, final, init, _⟩ := total_initSelf found (.obj c) v rows'
  have done := initSelf_keeps (.obj c) scope (Extends.refl s) saved
  rw [init] at done
  refine ⟨3, .obj c, final, done, ?_⟩
  intro k n
  change ((Next.over k <$> guarded (do
    let e ← selfScope env self name.spelling
    let (p, a, f) ← baseClassStart e name ctor []
    pure (.members e p a [], [.baseClassMembers e name self ctor [] a f]))) >>= Machine.run (n+2)) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, scope, made]
  change ((Next.over k <$> guarded (do
    give (.val (← baseClassFinish (hooks w n).expr inner name self ctor [] c closed [])))) >>= Machine.run n) t = _
  unfold install at write
  simp only [baseClassFinish, List.zip_nil_left, List.filterMap_nil, map_eq_pure_bind,
    guarded, attempt, M.bind_apply, write, init]
  rfl

mutual
/-- [OrdinaryFunctionCreate](https://tc39.es/ecma262/#sec-ordinaryfunctioncreate)
captures addresses. An immediate [GetBindingValue](https://tc39.es/ecma262/#sec-declarative-environment-records-getbindingvalue-n-s)
instead needs a live source outside the peer's region. Closed arithmetic
uses the same checked calculation as a scalar declaration. -/
private def element? (ready : State World.probe) (lookup : MachineExchange.Lookup P) (peer : Nat)
    (env : Env) : (e : Expr) → Option (PLift (Element P peer env e))
  | .obj ps => do
    let ⟨_, fields⟩ ← fields? ready lookup peer env ps
    return ⟨record fields⟩
  | .arr es => do
    let ⟨xs⟩ ← elements? ready lookup peer env es
    return ⟨xs.array⟩
  | .cls name self ctor [] => some ⟨emptyClass name self ctor⟩
  | .func f => some ⟨⟨fun _ _ => MachineRegion.Operand.func f, fun _ size => closure size⟩⟩
  | .var x => do
    let some src := (env.vars.lookup x).attach | none
    if away : src.val.region ≠ peer+1 then
      let ⟨_, live⟩ ← lookup src.val
      return ⟨⟨fun _ _ => MachineRegion.Operand.read fun c found =>
        (Option.some.inj (src.property.symm.trans found)) ▸ away, by
        rintro w t ⟨s, reached, same⟩ _
        obtain ⟨v, cell⟩ := live reached
        refine ⟨1, v, t, Extends.refl _, MachineProjection.Reads.named ?_⟩
        simp [readVar, src.property, M.bind_apply, getState, same _ away _ cell]
        rfl⟩⟩
    else none
  | e => do
    let rhs ← MachineReadBudget.closed? ready env e
    return ⟨⟨fun w _ => readOperand (rhs.run w), fun _ _ =>
      ⟨rhs.cost, rhs.value, _, Extends.refl _, rhs.run _ _⟩⟩⟩

private def elements? (ready : State World.probe) (lookup : MachineExchange.Lookup P) (peer : Nat)
    (env : Env) : (es : List Expr) → Option (PLift (Elements P peer env es))
  | [] => some ⟨⟨fun _ _ => MachineRegion.Elements.nil,
      fun _ size => ⟨1, [], _, Extends.refl _, size, Arguments.nil⟩⟩⟩
  | e :: es => do
    if plain : e.argument.1 = false then
      let ⟨head⟩ ← element? ready lookup peer env e
      let ⟨tail⟩ ← elements? ready lookup peer env es
      return ⟨Elements.cons plain head tail⟩
    else none

private def fields? (ready : State World.probe) (lookup : MachineExchange.Lookup P) (peer : Nat)
    (env : Env) : (ps : List PropDef) → Option {keys : List String // Fields P peer env ps keys}
  | [] => some ⟨[], fun _ _ => MachineRegion.Fields.nil,
      fun _ _ keep _ _ => ⟨0, _, keep, fun _ _ => rfl⟩⟩
  | .init name e :: ps => do
    let some raw := name.literalValue?.attach | none
    let ⟨key, converted⟩ ← MachineProjection.stringKey? ready raw.val
    let ⟨rhs⟩ ← element? ready lookup peer env e
    let ⟨keys, tail⟩ ← fields? ready lookup peer env ps
    if distinct : key ∉ keys then
      return ⟨key :: keys, Fields.init raw.property converted rhs distinct tail⟩
    else none
  | _ => none
end

def check? (ready : State World.probe) (lookup : MachineExchange.Lookup P) (peer : Nat) :
    (u : LinkedUnit) → Option (PLift ((∀ {w} {s : State w}, P w s → Available u peer s) ∧
      ∀ w, Confined w peer u))
  | (id, .decl kind x (e), env) => do
    let some dst := (env.vars.lookup x).attach | none
    if own : dst.val.region = id+1 then
      let ⟨live⟩ ← destination? lookup kind dst.val peer
      let ⟨rhs⟩ ← element? ready lookup peer env e
      return ⟨by
        constructor
        · intro w s reached
          exact availableAfter dst.property (live reached) fun t agree =>
            rhs.run ⟨s, reached, fun c away _ hit => (agree c away).trans hit⟩
        · intro w n
          refine MachineRegion.declaration (rhs.frame w _) ?_ kind (n+2)
          intro c found
          exact (Option.some.inj (dst.property.symm.trans found)) ▸ own⟩
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineReachedInitializer

end

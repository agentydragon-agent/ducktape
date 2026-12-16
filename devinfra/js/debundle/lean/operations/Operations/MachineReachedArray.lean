module

import Operations.MachinePlainObject
import Operations.MachineReadBudget
public import Operations.MachineUniform
public import Operations.OrderedExecution

public section

namespace EsmSplit.Approaches.Operations.MachineReachedArray

open CoreJS CoreJS.Machine MachineUniform OrderedMachine

variable {w : World} {s t : State w} {env : Env} {e : Expr} {es : List Expr}
  {P : (w : World) → State w → Prop} {peer : Nat}

/-- After the peer and any earlier elements, every existing binding outside
the peer's region retains its reached value. New bindings are allowed. -/
abbrev Inputs (P : (w : World) → State w → Prop) (peer : Nat) (t : State w) :=
  ∃ s : State w, P w s ∧ ∀ c : Addr, c.region ≠ peer+1 → ∀ b,
    s.cellAt c = some b → t.cellAt c = some b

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
  obtain ⟨reached, h, same⟩ := inputs
  have next : Inputs P peer u :=
    ⟨reached, h, fun c away b hit => first.cells c b (same c away b hit)⟩
  obtain ⟨j, vs, t, rest, rows, args⟩ := tail.run next (sizedAfter size first run)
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

mutual
/-- [OrdinaryFunctionCreate](https://tc39.es/ecma262/#sec-ordinaryfunctioncreate)
captures addresses. An immediate [GetBindingValue](https://tc39.es/ecma262/#sec-declarative-environment-records-getbindingvalue-n-s)
instead needs a live source outside the peer's region. Closed arithmetic
uses the same checked calculation as a scalar declaration. -/
private def element? (ready : State World.probe) (lookup : MachineExchange.Lookup P) (peer : Nat)
    (env : Env) : (e : Expr) → Option (PLift (Element P peer env e))
  | .arr es => do
    let ⟨xs⟩ ← elements? ready lookup peer env es
    return ⟨xs.array⟩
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
end

def check? (ready : State World.probe) (lookup : MachineExchange.Lookup P) (peer : Nat) :
    (u : LinkedUnit) → Option (PLift ((∀ {w} {s : State w}, P w s → Available u peer s) ∧
      ∀ w, Confined w peer u))
  | (id, .decl kind x (.arr es), env) => do
    let some dst := (env.vars.lookup x).attach | none
    if own : dst.val.region = id+1 then
      let ⟨live⟩ ← destination? lookup kind dst.val peer
      let ⟨xs⟩ ← elements? ready lookup peer env es
      return ⟨by
        constructor
        · intro w s reached
          exact availableAfter dst.property (live reached) fun t agree =>
            xs.array.run ⟨s, reached, fun c away _ hit => (agree c away).trans hit⟩
        · intro w n
          refine MachineRegion.declaration (xs.array.frame w _) ?_ kind (n+2)
          intro c found
          exact (Option.some.inj (dst.property.symm.trans found)) ▸ own⟩
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineReachedArray

end

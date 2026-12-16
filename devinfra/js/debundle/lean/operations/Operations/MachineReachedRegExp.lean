module

public import Operations.MachineExchange
import Operations.MachineRegExpLiteral
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.MachineReachedRegExp

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineExchange MachineConstruction

variable {w : World} {s : State w} {text : JSString} {data : RegExpData}
  {env : Env} {x : Name} {dst : Addr} {kind : DeclKind} {id peer : Nat}

/-- [EvaluateNew](https://tc39.es/ecma262/#sec-evaluatenew) on a validated
string has only a fresh allocation as its effect. The continuation can
use the tick that the nested Construct requires. -/
theorem operand {r : Nat} {R : Addr → Prop} (read : Native w)
    (valid : regexpConstructorData [.str text] = .ok data) :
    MachineRegion.Operand w r R env (.new (.prim (.globalRef "RegExp") []) [.str text]) := by
  intro k _ cont n
  by_cases low : n ≤ 11
  · intro s t v u _ ok
    have short := (Suspending.mono (W := w) n 11 low).run
      (.expr env (.new (.prim (.globalRef "RegExp") []) [.str text]), k) s
    have out := short.elim _root_.id fun h => h.trans (congrFun (exhausted read text env k) s)
    rw [out] at ok
    contradiction
  · rw [show n = n-12+12 by omega, evaluateNew read valid]
    exact (local_alloc _).bind' fun a => cont _ (.obj a)

/-- A confined expression producing a fresh object at a fixed cost,
independently of the continuation and the previous contents of the heap. -/
structure Allocation (w : World) (env : Env) (e : Expr) : Prop where
  confined : ∀ {r R}, MachineRegion.Operand w r R env e
  run : ∃ (o : Obj) (cost : Nat), ∀ {s t : State w} {a : Addr}, alloc o s = .ok a t →
    ∀ k n, Machine.run (n+cost) (.expr env e, k) s = Machine.run n (.ret (.val (.obj a)), k) t

/-- [RegExpCreate](https://tc39.es/ecma262/#sec-regexpcreate) for a parsed literal and
[RegExp ( pattern, flags )](https://tc39.es/ecma262/#sec-regexp-pattern-flags) for
one string both allocate a fresh object. Only the constructor case needs
a stable binding and pattern validation. -/
private def allocation? (ps : List HostPromise) (env : Env) :
    (e : Expr) → Option (PLift (∀ w, HostPromise.Worlds ps w → Allocation w env e))
  | .regexp data => some ⟨fun _ _ =>
      ⟨MachineRegion.Operand.regexp data, regexpObject data, 1, fun made => MachineRegExpLiteral.expression made⟩⟩
  | .new (.prim (.globalRef "RegExp") []) [.str pattern] => do
    let ⟨read⟩ ← MachineProjection.constructorRead? ps
    match valid : regexpConstructorData [.str pattern] with
    | .error _ => none
    | .ok data =>
      return ⟨fun w hw => by
        have native : Native w := (read w hw).readObservedRef_eq_pure (by decide)
        exact ⟨operand native valid, regexpObject data, 11, fun made => expression native valid made env⟩⟩
  | _ => none

/-- At a reached state the heap extent supplies the allocation row.
[BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization)
uses the linked lexical destination; [PutValue](https://tc39.es/ecma262/#sec-putvalue)
also requires a live mutable var cell. -/
theorem available {e : Expr} (rhs : Allocation w env e)
    (linked : env.vars.lookup x = some dst)
    (live : kind = .var → dst.region ≠ peer+1 ∧ ∃ old, s.cellAt dst = some ⟨some old, true⟩) :
    MachineUniform.Available (id, .decl kind x e, env) peer s := by
  obtain ⟨obj, cost, run⟩ := rhs.run
  intro n t same size
  change id+1 < t.heap.size at size
  let active := {t with region := id+1}
  have allocate : ∃ a u, alloc obj active = .ok a u := by
    simp only [alloc, active, Array.getElem?_eq_getElem size]
    exact ⟨_, _, rfl⟩
  obtain ⟨a, u, made⟩ := allocate
  have store : (if kind == .var then writeVar env x (.obj a) else initVar env x (.obj a)) u =
      .ok () (u.assign dst (.obj a)) := by
    split
    · rename_i isVar
      obtain ⟨away, old, cell⟩ := live (beq_iff_eq.mp isVar)
      apply MachineWriter.writeLive (old := old) linked
      unfold alloc at made
      split at made <;> cases made
      exact (same dst away).trans cell
    · simp only [initVar, linked]; rfl
  have done := MachineDeclaration.complete (run made) store (n+2)
  simp only [MachineUniform.action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
  rw [done]
  by_cases h : n+2 < cost+3
  · rw [ite_eq_left h]; exact .inl rfl
  · rw [ite_eq_right h]; exact .inr ⟨_, rfl⟩

/-- Check the destination once for both forms. The prefix may have
changed the entire heap; the var binding must still be writable. -/
def check? (ps : List HostPromise) {P : (w : World) → State w → Prop} (lookup : Lookup P)
    (u : LinkedUnit) (peer : Nat) :
    Option (PLift (∀ w, HostPromise.Worlds ps w →
      MachineUniform.Confined w peer u ∧
      ∀ s, P w s → MachineUniform.Available u peer s)) :=
  match u with
  | (i, .decl k name e, scope) => do
    let ⟨rhs⟩ ← allocation? ps scope e
    let some dest := (scope.vars.lookup name).attach | none
    if own : dest.val.region = i+1 then
      let ⟨live⟩ ← (show Option (PLift (k = .var → dest.val.region ≠ peer+1 ∧ LiveUnder P dest.val true)) from
        if h : k = .var then do
          let ⟨true, writable⟩ ← lookup dest.val | none
          if away : dest.val.region ≠ peer+1 then return ⟨fun _ => ⟨away, writable⟩⟩
          else none
        else some ⟨fun eq => (h eq).elim⟩)
      return ⟨by
        intro w hw
        have init := rhs w hw
        refine ⟨fun n => MachineRegion.declaration init.confined ?_ k (n+2),
          fun s reached => available init dest.property fun h => ⟨(live h).1, (live h).2 reached⟩⟩
        intro c hc
        rw [← Option.some.inj (dest.property.symm.trans hc)]
        exact own⟩
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineReachedRegExp

end

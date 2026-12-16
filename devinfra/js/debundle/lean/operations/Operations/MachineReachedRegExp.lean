module

public import Operations.MachineExchange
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

/-- At a reached state the heap extent supplies the allocation row.
[BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization)
uses the linked lexical destination; [PutValue](https://tc39.es/ecma262/#sec-putvalue)
also requires a live mutable var cell. -/
theorem available (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (linked : env.vars.lookup x = some dst)
    (live : kind = .var → dst.region ≠ peer+1 ∧ ∃ old, s.cellAt dst = some ⟨some old, true⟩) :
    MachineUniform.Available
      (id, .decl kind x (.new (.prim (.globalRef "RegExp") []) [.str text]), env) peer s := by
  intro n t same size
  change id+1 < t.heap.size at size
  let active := {t with region := id+1}
  have allocate : ∃ a u, alloc (regexpObject data) active = .ok a u := by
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
  have done := MachineDeclaration.complete (expression read valid made env) store (n+2)
  simp only [MachineUniform.action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
  rw [done]
  by_cases h : n+2 < 11+3
  · rw [ite_eq_left h]; exact .inl rfl
  · rw [ite_eq_right h]; exact .inr ⟨_, rfl⟩

/-- [RegExp ( pattern, flags )](https://tc39.es/ecma262/#sec-regexp-pattern-flags)
with one primitive string and implicit flags. Only the observed constructor
binding needs a host promise. The prefix may have changed the entire heap. -/
def check? (ps : List HostPromise) {P : (w : World) → State w → Prop} (lookup : Lookup P)
    (u : LinkedUnit) (peer : Nat) :
    Option (PLift (∀ w, HostPromise.Worlds ps w →
      (∀ n, Local (u.id+1) (fun c => c.region ≠ peer+1)
        (Machine.execStmt (n+2) u.env u.stmt : M w Flow)) ∧
      ∀ s, P w s → MachineUniform.Available u peer s)) :=
  match u with
  | (i, .decl k name (.new (.prim (.globalRef "RegExp") []) [.str pattern]), scope) => do
    let ⟨read⟩ ← MachineProjection.constructorRead? ps
    let some dest := (scope.vars.lookup name).attach | none
    if own : dest.val.region = i+1 then
      let ⟨live⟩ ← (show Option (PLift (k = .var → dest.val.region ≠ peer+1 ∧ LiveUnder P dest.val true)) from
        if h : k = .var then do
          let ⟨true, writable⟩ ← lookup dest.val | none
          if away : dest.val.region ≠ peer+1 then return ⟨fun _ => ⟨away, writable⟩⟩
          else none
        else some ⟨fun eq => (h eq).elim⟩)
      match valid : regexpConstructorData [.str pattern] with
      | .error _ => none
      | .ok data =>
        return ⟨by
          intro w hw
          have native : Native w := (read w hw).readObservedRef_eq_pure (by decide)
          refine ⟨fun n => MachineRegion.declaration (operand native valid) ?_ k (n+2),
            fun s reached => available native valid dest.property fun h => ⟨(live h).1, (live h).2 reached⟩⟩
          intro c hc
          rw [← Option.some.inj (dest.property.symm.trans hc)]
          exact own⟩
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineReachedRegExp

end

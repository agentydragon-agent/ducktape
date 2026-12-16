module

public import Operations.MachineConstantCall
public import Operations.MachineExchange

public section

namespace EsmSplit.Approaches.Operations.MachineReachedConstant

open CoreJS CoreJS.LinkedBehavior MachineExchange

variable {source w : World} {s : State source} {P : (w : World) → State w → Prop}

/-- Reduce both orders to the same independent literal writes. Below
the call boundary the peer can only succeed or exhaust: an abrupt
completion there would make the two orders observably different. -/
theorem commuteCall {env : Env} {f x : Name} {kind : DeclKind} {i : Nat} {peer : LinkedUnit}
    (call : SharedPrefix.Constant s env f)
    (literal : Write P (i, .decl kind x (.num call.value), env))
    (other : Write P peer)
    (safe : literal.cell ≠ other.cell ∧ other.cell ∉ literal.reads ∧ literal.cell ∉ other.reads)
    (away : call.src ≠ other.cell) (tail : List LinkedUnit) (n : Nat) {t : State w}
    (reached : P w t) (binding : t.cellAt call.src = s.cellAt call.src)
    (object : t.objAt call.addr = s.objAt call.addr) :
    Machine.runUnits (n+2) ((i, .decl kind x (.call (.var f) []), env) :: peer :: tail) t =
    Machine.runUnits (n+2) (peer :: (i, .decl kind x (.call (.var f) []), env) :: tail) t := by
  have run (u : State w) (cell : u.cellAt call.src = s.cellAt call.src)
      (obj : u.objAt call.addr = s.objAt call.addr) :
      inRegion i (Machine.execStmt (n+2) env (.decl kind x (.call (.var f) []))) u =
        if n+2 < 13 then .fuel else inRegion i (Machine.execStmt (n+2) env (.decl kind x (.num call.value))) u := by
    rw [inRegion_result, MachineConstantCall.replay call {u with region := i+1} cell obj]
    by_cases low : n+2 < 13
    · rw [ite_eq_left low, ite_eq_left low]
    · rw [ite_eq_right low, ite_eq_right low, inRegion_result]
  obtain ⟨j, stmt, vars⟩ := peer
  have before := run t binding object
  have after := run {t.assign other.cell (other.value t reached) with region := 0}
    ((State.cellAt_assign_other t other.cell _ call.src away).trans binding) object
  have one := other.run reached n t (.refl _ _)
  simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt] at one
  by_cases low : n < 2
  · have short : n+2 < 13 := by omega
    simp only [Machine.runUnits, M.bind_apply, before, one, ite_eq_left low, ite_eq_left short]
  rw [ite_eq_right low] at one
  have same := MachineExchange.commute literal other safe tail n reached
  simp only [Machine.runUnits, M.bind_apply, before, one, after] at same ⊢
  by_cases short : n+2 < 13
  · simp only [ite_eq_left short]
  · simpa only [ite_eq_right short] using same

/-- The prefix may suspend, allocate or enqueue reactions. Only its
successful outcomes must preserve the resolved binding and object.
Liveness alone would allow rebinding to a different callable. -/
structure Swap (s : State source) (P : (w : World) → State w → Prop) (a b : LinkedUnit) where
  src : Addr
  addr : Addr
  run : ∀ {w : World} (start : State w) (pre tail : List LinkedUnit) (n : Nat),
    (∀ t, Machine.runUnits (n+2) pre start = .ok () t →
      P w t ∧ t.cellAt src = s.cellAt src ∧ t.objAt addr = s.objAt addr) →
    Machine.runUnits (n+2) (pre ++ a :: b :: tail) start =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) start

/-- Resolve the call in the reference state and compare actual cell
addresses, including the callee read, against the peer write. -/
def check? (s : State source) (lookup : Lookup P) : (a b : LinkedUnit) → Option (Swap s P a b)
  | (i, .decl kind x (.call (.var f) []), env), b => do
    let call ← SharedPrefix.constant? s env f
    let literal ← write? lookup (i, .decl kind x (.num call.value), env)
    let other ← write? lookup b
    if safe : (literal.cell ≠ other.cell ∧ other.cell ∉ literal.reads ∧ literal.cell ∉ other.reads) ∧
        call.src ≠ other.cell then
      return ⟨call.src, call.addr, by
        intro w start pre tail n post
        simp only [MachineExchange.append, M.bind_apply]
        cases ran : Machine.runUnits (n+2) pre start with
        | ok _ t =>
          obtain ⟨reached, binding, object⟩ := post t ran
          exact commuteCall call literal other safe.1 safe.2 tail n reached binding object
        | _ => rfl⟩
    else none
  | _, _ => none

end EsmSplit.Approaches.Operations.MachineReachedConstant

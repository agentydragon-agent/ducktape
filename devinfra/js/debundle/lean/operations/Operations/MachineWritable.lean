module

public import Operations.MachineUniform
import Operations.MachineRead
import Operations.MachineWriter

public section

namespace EsmSplit.Approaches.Operations.MachineWritable

open CoreJS CoreJS.Machine MachineUniform

variable {c : Addr} {u : LinkedUnit}

/-- On reaching the next unit the binding can still be assigned, even if
its previous value changed. No premise about jobs, world or entry region. -/
@[expose] def Preserves (c : Addr) (pre : List LinkedUnit) : Prop :=
  ∀ {w : World} {n : Nat} {s t : State w} {old : Val},
    Machine.runUnits n pre s = .ok () t → s.cellAt c = some ⟨some old, true⟩ →
    ∃ v, t.cellAt c = some ⟨some v, true⟩

def Step (c : Addr) (u : LinkedUnit) : Prop :=
  ∀ {w : World} {n : Nat} {s t : State w} {f : Flow} {old : Val},
    action w n u s = .ok f t → s.cellAt c = some ⟨some old, true⟩ →
    ∃ v, t.cellAt c = some ⟨some v, true⟩

/-- Increasing the budget preserves a successful run. This lets a rule
proved at n+8 cover even the smallest successful prefix. -/
theorem Step.cons {us : List LinkedUnit} (head : Step c u) (tail : Preserves c us) :
    Preserves c (u :: us) := by
  intro w n s t old ok live
  have more := Machine.Suspending.runUnits_le (Nat.le_add_right n 8) (u :: us) s
  rw [ok] at more
  rcases more with impossible | same
  · contradiction
  have run : (action w n u >>= fun _ => Machine.runUnits (n+8) us) s = .ok () t := same.symm
  obtain ⟨_, _, first, rest⟩ := bind_ok run
  obtain ⟨_, after⟩ := head first live
  exact tail rest after

/-- A declaration confined to a different region may allocate or capture c. -/
theorem Step.confined {peer : Nat} (frame : Confined peer u) (away : c.region ≠ u.id+1) :
    Step c u := by
  intro w n s t f old run live
  obtain ⟨v, ran, rfl⟩ := inRegion_ok_state run
  obtain ⟨H, C, rfl, _⟩ := frame w n _ _ _ _ (Sees.refl rfl) ran
  exact ⟨old, (State.cellAt_put {s with region := u.id+1} _ H C c).trans
    ((ite_eq_right away).trans live)⟩

/-- PutValue (#sec-putvalue) through a named reference to the protected
cell. SetMutableBinding (#sec-declarative-environment-records-setmutablebinding-n-v-s)
replaces its value, without changing the binding's mutability. -/
theorem Step.assign {env : Env} {x : Name} {e : Expr} {v : Val} {id : Nat}
    (linked : env.vars.lookup x = some c) (lit : e.literalValue? = some v) :
    Step c (id, .expr (.assign (.var x) e), env) := by
  intro w n s t f old run live
  obtain ⟨z, ran, rfl⟩ := inRegion_ok_state run
  let active := {s with region := id+1}
  have ready : active.cellAt c = some ⟨some old, true⟩ := live
  have read := MachineProjection.Reads.literal (s := active) (env := env) lit
  change (Machine.run (n+4) (.expr env e, [.assignPut env (.name x), .exprStmt]) >>=
    Ret.flow?) active = .ok f z at ran
  rw [M.bind_apply, read _ (n+3), MachineWriter.put linked ready v [.exprStmt] (n+2)] at ran
  change Res.ok Flow.normal (active.assign c v) = .ok f z at ran
  cases ran
  refine ⟨v, ?_⟩
  change (active.assign c v).cellAt c = _
  rw [State.cellAt_assign_self, ready]
  rfl

private def step? (c : Addr) : (u : LinkedUnit) → Option (PLift (Step c u))
  | (_, .expr (.assign (.var x) e), env) => do
    if linked : env.vars.lookup x = some c then
      match lit : e.literalValue? with
      | some _ => return ⟨Step.assign linked lit⟩
      | none => none
    else none
  | u => do
    if away : c.region ≠ u.id+1 then
      let ⟨frame⟩ ← MachineRegion.confined? u.id u
      return ⟨Step.confined frame away⟩
    else none

/-- Check the prefix without running it or fixing the old value. -/
def check (c : Addr) : (us : List LinkedUnit) → Option (PLift (Preserves c us))
  | [] => some ⟨by intro w n s t old ok live; cases ok; exact ⟨old, live⟩⟩
  | u :: us => do
    let ⟨head⟩ ← step? c u
    let ⟨tail⟩ ← check c us
    return ⟨head.cons tail⟩

end EsmSplit.Approaches.Operations.MachineWritable

end

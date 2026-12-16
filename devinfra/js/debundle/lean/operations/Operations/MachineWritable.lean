module

public import Operations.MachineUniform
import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachineWritable

open CoreJS CoreJS.Machine MachineUniform

/-- An unknown effect forgets the binding. A successful PutValue can
establish its presence again, independently of the preceding code. -/
inductive Fact where
  | unknown
  | bound (live mutable : Bool)

variable {c dst : Addr} {u : LinkedUnit} {before after : Fact} {w : World} {s t : State w}

@[expose] def Present (c : Addr) (fact : Fact) (s : State w) : Prop :=
  match fact with
  | .unknown => True
  | .bound live mutable => ∃ old, s.cellAt c = some ⟨old, mutable⟩ ∧ old.isSome = live

/-- Only prefixes reaching the next unit need to leave a readable binding. -/
@[expose] def Preserves (c : Addr) (pre : List LinkedUnit) (fact : Fact) (mutable : Bool) : Prop :=
  ∀ {w : World} {n : Nat} {s t : State w},
    Machine.runUnits n pre s = .ok () t → Present c fact s →
    ∃ v, t.cellAt c = some ⟨some v, mutable⟩

def Step (c : Addr) (u : LinkedUnit) (before after : Fact) : Prop :=
  ∀ {w : World} {n : Nat} {s t : State w} {f : Flow},
    action w (n+6) u s = .ok f t → Present c before s → Present c after t

/-- Increasing the budget preserves a successful run. This lets a rule
proved at n+8 cover even the smallest successful prefix. -/
theorem Step.cons {mutable : Bool} {us : List LinkedUnit} (head : Step c u before after)
    (tail : Preserves c us after mutable) : Preserves c (u :: us) before mutable := by
  intro w n s t ok live
  have more := Machine.Suspending.runUnits_le (Nat.le_add_right n 8) (u :: us) s
  rw [ok] at more
  rcases more with impossible | same
  · contradiction
  have run : (action w (n+6) u >>= fun _ => Machine.runUnits (n+8) us) s = .ok () t := same.symm
  obtain ⟨_, _, first, rest⟩ := bind_ok run
  exact tail rest (head first live)

/-- A declaration confined to a different region may allocate or capture c. -/
theorem Step.confined {peer : Nat} (frame : Confined peer u) (away : c.region ≠ u.id+1) :
    Step c u before before := by
  intro w n s t f run live
  cases before
  · trivial
  obtain ⟨v, ran, rfl⟩ := inRegion_ok_state run
  obtain ⟨H, C, rfl, _⟩ := frame w (n+6) _ _ _ _ (Sees.refl rfl) ran
  obtain ⟨old, cell, bit⟩ := live
  exact ⟨old, (State.cellAt_put {s with region := u.id+1} _ H C c).trans
    ((ite_eq_right away).trans cell), bit⟩

def Fact.store (before : Fact) (c dst : Addr) (put : Bool) : Fact :=
  if c = dst then
    if put then .bound true true else
      match before with
      | .unknown => .unknown
      | .bound _ mutable => .bound true mutable
  else before

/-- SetMutableBinding (#sec-declarative-environment-records-setmutablebinding-n-v-s)
requires an initialized mutable binding. InitializeBinding
(#sec-declarative-environment-records-initializebinding-n-v) needs prior
evidence the cell exists in this model. Compare addresses, not names. -/
private theorem stored {put : Bool} (live : Present c before s) (v : Val)
    (writable : put = true → ∃ old, s.cellAt dst = some ⟨some old, true⟩) :
    Present c (before.store c dst put) (s.assign dst v) := by
  unfold Fact.store
  split
  · subst dst
    split
    · rename_i h
      obtain ⟨_, cell⟩ := writable h
      exact ⟨some v, (s.cellAt_assign_self c v).trans (by rw [cell]; rfl), rfl⟩
    · cases before with
      | unknown => trivial
      | bound =>
        obtain ⟨old, cell, bit⟩ := live
        exact ⟨some v, (s.cellAt_assign_self c v).trans (by rw [cell]; rfl), rfl⟩
  · rename_i away
    cases before with
    | unknown => trivial
    | bound =>
      obtain ⟨old, cell, bit⟩ := live
      exact ⟨old, (s.cellAt_assign_other dst v c away).trans cell, bit⟩

private theorem write_ok {env : Env} {x : Name} {v : Val}
    (linked : env.vars.lookup x = some dst) (ok : writeVar env x v s = .ok () t) :
    t = s.assign dst v ∧ ∃ old, s.cellAt dst = some ⟨some old, true⟩ := by
  simp only [writeVar, linked, M.bind_apply, getState] at ok
  cases cell : s.cellAt dst with
  | none => rw [cell] at ok; cases ok
  | some b =>
    rcases b with ⟨_ | _, _ | _⟩ <;> rw [cell] at ok <;> cases ok
    exact ⟨rfl, _, rfl⟩

/-- PutValue (#sec-putvalue) in a simple assignment statement. The target
can be any linked cell. Only a successful store can reach the next unit. -/
theorem Step.assign {env : Env} {x : Name} {e : Expr} {v : Val} {id : Nat}
    (linked : env.vars.lookup x = some dst) (lit : e.literalValue? = some v) :
    Step c (id, .expr (.assign (.var x) e), env) before (before.store c dst true) := by
  intro w n s t f run live
  obtain ⟨z, ran, rfl⟩ := inRegion_ok_state run
  let active := {s with region := id+1}
  change (Machine.run (n+4) (.expr env e, [.assignPut env (.name x), .exprStmt]) >>=
    Ret.flow?) active = .ok f z at ran
  have finish (m : M w Unit) :
      ((Next.over [.exprStmt] <$> guarded (do m; give (.val v))) >>=
        Machine.run (n+2) >>= Ret.flow?) active = (m >>= fun _ => pure Flow.normal) active := by
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases m active <;> rfl
  have read := MachineProjection.Reads.literal (s := active) (env := env) lit
  rw [M.bind_apply, read _ (n+3)] at ran
  have step := finish (writeVar env x v)
  simp only [M.bind_apply] at step
  have ok : (writeVar env x v >>= fun _ => pure Flow.normal) active = .ok f z :=
    step.symm.trans ran
  obtain ⟨_, mid, put, done⟩ := bind_ok ok
  cases done
  obtain ⟨rfl, activeCell⟩ := write_ok linked put
  exact stored live v (fun _ => activeCell)

theorem Step.declaration {env : Env} {x : Name} {e : Expr} {v : Val} {id : Nat} {kind : DeclKind}
    (linked : env.vars.lookup x = some dst) (lit : e.literalValue? = some v) :
    Step c (id, .decl kind x e, env) before (before.store c dst (kind == .var)) := by
  intro w n s t f run live
  obtain ⟨z, ran, rfl⟩ := inRegion_ok_state run
  let active := {s with region := id+1}
  change Machine.execStmt (n+8) env (.decl kind x e) active = .ok f z at ran
  rw [OrderedMachine.literal lit, SharedPrefix.finish env kind x v (n+3)] at ran
  obtain ⟨_, mid, put, done⟩ := bind_ok ran
  cases done
  split at put
  · obtain ⟨rfl, activeCell⟩ := write_ok linked put
    exact stored live v (fun _ => activeCell)
  · simp only [initVar, linked] at put
    cases put
    exact stored live v (by intro; contradiction)

private def step? (c : Addr) (live : Fact) :
    (u : LinkedUnit) → Option {next // Step c u live next}
  | (_, .expr (.assign (.var x) e), env) =>
    match linked : env.vars.lookup x, lit : e.literalValue? with
    | some _, some _ => some ⟨_, Step.assign linked lit⟩
    | _, _ => none
  | (id, .decl kind x e, env) => do
    match linked : env.vars.lookup x, lit : e.literalValue? with
    | some _, some _ => return ⟨_, Step.declaration linked lit⟩
    | _, _ =>
      if away : c.region ≠ id+1 then
        let ⟨frame⟩ ← MachineRegion.confined? id (id, .decl kind x e, env)
        return ⟨_, Step.confined frame away⟩
      else none
  | _ => none

/-- Check initialization without predicting a value. Unknown steps leave
no guarantee; a later successful named store can establish a new one. -/
def check (c : Addr) : (us : List LinkedUnit) → (fact : Fact) →
    Option {mutable // Preserves c us fact mutable}
  | [], .bound true mutable => some ⟨mutable, by
    intro w n s t ok live
    cases ok
    obtain ⟨_ | v, cell, bit⟩ := live
    · contradiction
    exact ⟨v, cell⟩⟩
  | [], _ => none
  | u :: us, fact => do
    let ⟨next, head⟩ := (step? c fact u).getD ⟨.unknown, fun _ _ => trivial⟩
    let ⟨mutable, tail⟩ ← check c us next
    return ⟨mutable, head.cons tail⟩

end EsmSplit.Approaches.Operations.MachineWritable

end

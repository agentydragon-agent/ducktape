module

public import Operations.MachineUniform
import EsmSplit.CoreJS.MachineCompose
import EsmSplit.CoreJS.MachineExtentAll
import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachineWritable

open CoreJS CoreJS.Machine MachineUniform

/-- A bound slot has known mutability. The live bit is a lower bound:
false leaves its current value (including possible initialization) open. -/
inductive Fact where
  | unknown
  | bound (live mutable : Bool)

variable {c dst : Addr} {u : LinkedUnit} {before after : Fact} {w : World} {s t : State w}

@[expose] def Present (c : Addr) (fact : Fact) (s : State w) : Prop :=
  match fact with
  | .unknown => True
  | .bound live mutable => ∃ old, s.cellAt c = some ⟨old, mutable⟩ ∧ (live → old.isSome)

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

/-- A successful prefix keeps existing cells, their mutability, and any
already established initialization. No assumption on the stored value. -/
theorem Step.persistent : Step c u before before := by
  intro w n s t f run live
  cases before
  · trivial
  obtain ⟨old, cell, bit⟩ := live
  have ran : Machine.runUnits (n+8) [u] s = .ok () t := by
    change (action w (n+6) u >>= fun _ => pure ()) s = _
    rw [M.bind_apply, run]
    rfl
  obtain ⟨v, stored, keeps⟩ := Extent.bindings ran cell
  exact ⟨v, stored, fun h => keeps (bit h)⟩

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
      exact ⟨some v, (s.cellAt_assign_self c v).trans (by rw [cell]; rfl), id⟩
    · cases before with
      | unknown => trivial
      | bound =>
        obtain ⟨old, cell, bit⟩ := live
        exact ⟨some v, (s.cellAt_assign_self c v).trans (by rw [cell]; rfl), id⟩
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

private theorem declarationStore {env : Env} {kind : DeclKind} {x : Name} {v : Val} {f : Flow}
    (linked : env.vars.lookup x = some dst) (live : Present c before s)
    (ran : ((if kind == .var then writeVar env x v else initVar env x v) >>=
      fun _ => pure Flow.normal) s = .ok f t) :
    Present c (before.store c dst (kind == .var)) t := by
  obtain ⟨_, mid, put, done⟩ := bind_ok ran
  cases done
  split at put
  · obtain ⟨rfl, activeCell⟩ := write_ok linked put
    exact stored live v (fun _ => activeCell)
  · simp only [initVar, linked] at put
    cases put
    exact stored live v (by intro; contradiction)

/-- Follow the initializer above its pending declaration frame. Await
(#sec-await) can save the frame, but a paused result cannot pass Ret.flow?.
Only returning a value to this frame can complete the declaration. -/
private theorem declarationExit {env : Env} {kind : DeclKind} {x : Name} {f : Flow}
    {n : Nat} {cfg : Config}
    (ran : (Machine.run n (cfg.under [.declStmt env kind x]) >>= Ret.flow?) s = .ok f t) :
    ∃ mid v, Extent.Preserved s mid ∧
      ((if kind == .var then writeVar env x v else initVar env x v) >>=
        fun _ => pure Flow.normal) mid = .ok f t := by
  induction n generalizing cfg s with
  | zero => contradiction
  | succ n ih =>
    cases hc : cfg.finished? (W := w) with
    | some r =>
      have more := M.le_bind ((Machine.Suspending.mono (W := w) (n+1) (n+3) (by omega)).run
        (cfg.under [.declStmt env kind x])) (fun r => M.le_refl (Ret.flow? r)) s
      rw [ran] at more
      rcases more with bad | same
      · contradiction
      rcases Config.finished_cases hc with ⟨v, rfl⟩ | ⟨r, rfl⟩
      · contradiction
      cases r <;> try contradiction
      case vals vs =>
        match vs with
        | [] | [_] | _ :: _ :: _ => contradiction
      rename_i v
      change .ok f t = (Machine.run (n+3) (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) s at same
      rw [SharedPrefix.finish] at same
      exact ⟨s, v, Extent.unchanged rfl rfl, same.symm⟩
    | none =>
      rw [Machine.run] at ran
      unfold Config.stop? at ran
      rw [Config.finished?_under hc] at ran
      cases hp : (cfg.under [.declStmt env kind x]).pause? (W := w) with
      | some p =>
        obtain ⟨read, fs⟩ := p
        rw [hp] at ran
        change (((fun v => Ret.paused v fs) <$> read) >>= Ret.flow?) s = _ at ran
        simp only [map_eq_pure_bind, M.bind_apply] at ran
        cases e : read s <;> rw [e] at ran <;> contradiction
      | none =>
        rw [hp] at ran
        change (step (hooks w n) (cfg.under [.declStmt env kind x]) >>= Machine.run n >>=
          Ret.flow?) s = _ at ran
        rw [step_under _ _ _ hc, map_eq_pure_bind, bind_assoc, bind_assoc] at ran
        simp only [pure_bind] at ran
        obtain ⟨next, z, advanced, rest⟩ := bind_ok ran
        obtain ⟨mid, v, kept, store⟩ := ih rest
        exact ⟨mid, v, ((Extent.advance Extent.effects n (Extent.all n) cfg).of_ok advanced).trans kept, store⟩

theorem Step.declaration {env : Env} {x : Name} {e : Expr} {id : Nat} {kind : DeclKind}
    (linked : env.vars.lookup x = some dst) :
    Step c (id, .decl kind x e, env) before (before.store c dst (kind == .var)) := by
  intro w n s t f run live
  obtain ⟨z, ran, rfl⟩ := inRegion_ok_state run
  let active := {s with region := id+1}
  change (Machine.run (n+7) (.expr env e, [.declStmt env kind x]) >>= Ret.flow?) active =
    .ok f z at ran
  obtain ⟨mid, v, kept, put⟩ := declarationExit (cfg := (.expr env e, []))
    (env := env) (kind := kind) (x := x) ran
  have known : Present c before mid := by
    cases before
    · trivial
    obtain ⟨old, cell, bit⟩ := live
    obtain ⟨cur, found, keeps⟩ := kept.bindings (a := c) cell
    exact ⟨cur, found, fun h => keeps (bit h)⟩
  exact declarationStore (t := z) linked known put

private def step? (c : Addr) (live : Fact) :
    (u : LinkedUnit) → Option {next // Step c u live next}
  | (_, .expr (.assign (.var x) e), env) =>
    match linked : env.vars.lookup x, lit : e.literalValue? with
    | some _, some _ => some ⟨_, Step.assign linked lit⟩
    | _, _ => none
  | (_, .decl _ x _, env) => do
    let some dst := (env.vars.lookup x).attach | none
    return ⟨_, Step.declaration dst.property⟩
  | _ => none

/-- Successful effects preserve existing slots. A recognized store can
also establish liveness without predicting a value. -/
def check (c : Addr) : (us : List LinkedUnit) → (fact : Fact) →
    Option {mutable // Preserves c us fact mutable}
  | [], .bound true mutable => some ⟨mutable, by
    intro w n s t ok live
    cases ok
    obtain ⟨_ | v, cell, bit⟩ := live
    · exact absurd (bit rfl) (by decide)
    exact ⟨v, cell⟩⟩
  | [], _ => none
  | u :: us, fact => do
    let ⟨next, head⟩ := (step? c fact u).getD ⟨fact, Step.persistent⟩
    let ⟨mutable, tail⟩ ← check c us next
    return ⟨mutable, head.cons tail⟩

end EsmSplit.Approaches.Operations.MachineWritable

end

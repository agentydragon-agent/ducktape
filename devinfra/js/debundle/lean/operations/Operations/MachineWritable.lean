module

public import Operations.MachineUniform
import EsmSplit.CoreJS.MachineCompose
import EsmSplit.CoreJS.MachineExtentAll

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

private theorem bindingStore {env : Env} {kind : DeclKind} {x : Name} {v : Val} {f : Flow}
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

/-- A successful statement reaches the pending frames with a return or
a throw (which a handler may catch). Await (#sec-await) can save the
frames, but a paused result cannot pass Ret.flow?. -/
private theorem flowUnder_ok {f : Flow} {n : Nat} {cfg : Config} {k : List Frame}
    (ran : (Machine.run n (cfg.under k) >>= Ret.flow?) s = .ok f t) :
    ∃ m mid, ∃ ctrl : Control, m ≤ n ∧ Extent.Preserved s mid ∧
      ((∃ v, ctrl = .raise v) ∨ ∃ r, ctrl = .ret r) ∧
      (Machine.run m (ctrl, k) >>= Ret.flow?) mid = .ok f t := by
  induction n generalizing cfg s with
  | zero => contradiction
  | succ n ih =>
    cases hc : cfg.finished? (W := w) with
    | some r =>
      rcases Config.finished_cases hc with ⟨v, rfl⟩ | ⟨r, rfl⟩
      · exact ⟨n+1, s, .raise v, Nat.le_refl _, Extent.unchanged rfl rfl, .inl ⟨v, rfl⟩, ran⟩
      · exact ⟨n+1, s, .ret r, Nat.le_refl _, Extent.unchanged rfl rfl, .inr ⟨r, rfl⟩, ran⟩
    | none =>
      rw [Machine.run] at ran
      unfold Config.stop? at ran
      rw [Config.finished?_under hc] at ran
      cases hp : (cfg.under k).pause? (W := w) with
      | some p =>
        obtain ⟨read, fs⟩ := p
        rw [hp] at ran
        change (((fun v => Ret.paused v fs) <$> read) >>= Ret.flow?) s = _ at ran
        simp only [map_eq_pure_bind, M.bind_apply] at ran
        cases e : read s <;> rw [e] at ran <;> contradiction
      | none =>
        rw [hp] at ran
        change (step (hooks w n) (cfg.under k) >>= Machine.run n >>=
          Ret.flow?) s = _ at ran
        rw [step_under _ _ _ hc, map_eq_pure_bind, bind_assoc, bind_assoc] at ran
        simp only [pure_bind] at ran
        obtain ⟨next, z, advanced, rest⟩ := bind_ok ran
        obtain ⟨m, mid, ctrl, le, kept, done, exit⟩ := ih rest
        have first := (Extent.advance Extent.effects n (Extent.all n) cfg).of_ok advanced
        exact ⟨m, mid, ctrl, le.step, first.trans kept, done, exit⟩

/-- Both a declaration and a plain named assignment end with one binding
store. Only the RHS can run further user code before that store. -/
private theorem storeExit {env : Env} {kind : DeclKind} {x : Name} {f : Flow} {e : Expr}
    {n : Nat} {k : List Frame} (linked : env.vars.lookup x = some dst)
    (frames : k = [.declStmt env kind x] ∨
      (kind = .var ∧ k = [.assignPut env (.name x), .exprStmt]))
    (live : Present c before s)
    (ran : (Machine.run n (.expr env e, k) >>= Ret.flow?) s = .ok f t) :
    Present c (before.store c dst (kind == .var)) t := by
  obtain ⟨m, mid, ctrl, _, kept, done, exit⟩ :=
    flowUnder_ok (cfg := (.expr env e, [])) (k := k) ran
  have known : Present c before mid := by
    cases before
    · trivial
    obtain ⟨old, cell, bit⟩ := live
    obtain ⟨cur, found, keeps⟩ := kept.bindings cell
    exact ⟨cur, found, fun h => keeps (bit h)⟩
  have more := M.le_bind ((Machine.Suspending.mono (W := w) m (m+3) (by omega)).run
    (ctrl, k)) (fun r => M.le_refl (Ret.flow? r)) mid
  rw [exit] at more
  rcases more with bad | same
  · contradiction
  rcases done with ⟨v, rfl⟩ | ⟨r, rfl⟩
  · rcases frames with rfl | ⟨_, rfl⟩ <;> contradiction
  cases r <;> try (rcases frames with rfl | ⟨_, rfl⟩ <;> contradiction)
  case vals vs =>
    match vs with
    | [] | [_] | _ :: _ :: _ => rcases frames with rfl | ⟨_, rfl⟩ <;> contradiction
  rename_i v
  apply bindingStore (v := v) linked known
  rcases frames with rfl | ⟨rfl, rfl⟩
  · rw [SharedPrefix.finish] at same
    exact same.symm
  · have finish (op : M w Unit) :
        ((Next.over [.exprStmt] <$> guarded (do op; give (.val v))) >>=
          Machine.run (m+2) >>= Ret.flow?) mid = (op >>= fun _ => pure Flow.normal) mid := by
      simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
      cases op mid <;> rfl
    exact (finish (writeVar env x v)).symm.trans same.symm

/-- PutValue (#sec-putvalue) in a simple assignment statement. The target
can be any linked cell. Only a successful store can reach the next unit. -/
theorem Step.assign {env : Env} {x : Name} {e : Expr} {id : Nat}
    (linked : env.vars.lookup x = some dst) :
    Step c (id, .expr (.assign (.var x) e), env) before (before.store c dst true) := by
  intro w n s t f run live
  obtain ⟨z, ran, rfl⟩ := inRegion_ok_state run
  let active := {s with region := id+1}
  change (Machine.run (n+4) (.expr env e, [.assignPut env (.name x), .exprStmt]) >>=
    Ret.flow?) active = .ok f z at ran
  exact storeExit (s := active) (t := z) (kind := .var) linked (.inr ⟨rfl, rfl⟩) live ran

theorem Step.declaration {env : Env} {x : Name} {e : Expr} {id : Nat} {kind : DeclKind}
    (linked : env.vars.lookup x = some dst) :
    Step c (id, .decl kind x e, env) before (before.store c dst (kind == .var)) := by
  intro w n s t f run live
  obtain ⟨z, ran, rfl⟩ := inRegion_ok_state run
  let active := {s with region := id+1}
  change (Machine.run (n+7) (.expr env e, [.declStmt env kind x]) >>= Ret.flow?) active =
    .ok f z at ran
  exact storeExit (s := active) (t := z) linked (.inl rfl) live ran

private def step? (c : Addr) (live : Fact) :
    (u : LinkedUnit) → Option {next // Step c u live next}
  | (_, .expr (.assign (.var x) _), env) => do
    let some dst := (env.vars.lookup x).attach | none
    return ⟨_, Step.assign dst.property⟩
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

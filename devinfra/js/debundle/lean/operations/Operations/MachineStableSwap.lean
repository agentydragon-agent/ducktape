module

public import Operations.MachineProjection
public import Operations.MachineSchedule
public import Operations.MachineWriter

public section

namespace EsmSplit.Approaches.Operations.MachineStableSwap

open CoreJS CoreJS.LinkedBehavior MachineProjection OrderedMachine

/-- GetValue (#sec-getvalue) on the reached store. Link instantiation leaves
bindings and heap intact; the world itself must satisfy each host read. -/
structure Read (ps : List HostPromise) (s : State World.probe) (env : Env) (e : Expr) where
  value : Val
  cost : Nat
  run : ∀ w, HostPromise.Worlds ps w → ∀ d r,
    Reads {linkState w d s with region := r} env e cost value

def read? (ps : List HostPromise) (s : State World.probe) (env : Env) :
    (e : Expr) → Option (Read ps s env e)
  | .get (.prim (.globalRef name) []) (.str key) =>
    (HostPromise.intrinsics ps).attach.findSome? fun ⟨d, mem⟩ => do
      let ⟨same⟩ ← d.readMatch (.get (.prim (.globalRef name) []) (.str key))
      let ⟨direct⟩ ← d.directRead?
      return ⟨d.property.value.val, 7, by
        intro w hw display r
        rw [same]
        exact Reads.intrinsic (HostPromise.intrinsics_worlds hw d mem) direct⟩
  | e => do
    match lit : e.literalValue? with
    | some v => return ⟨v, 1, by
        intro w _ d r k n
        cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;>
          subst v <;> rfl⟩
    | none =>
      let path ← path? (fun _ => True) s env e
      return ⟨path.value, pathExtra e + 1, fun _ _ _ _ => path.replay _ rfl (fun _ _ => rfl)⟩

open CoreJS.Machine

variable {w : World} {s t : State w} {env : Env} {e : Expr} {cost : Nat} {v : Val}

private theorem readRun (h : Reads s env e cost v) (n : Nat) (k : List Frame) :
    Machine.run n (.expr env e, k) s = Machine.run (n-cost) (.ret (.val v), k) s := by
  by_cases enough : cost ≤ n
  · simpa only [Nat.sub_add_cancel enough] using h k (n-cost)
  rw [Nat.sub_eq_zero_of_le (by omega : n ≤ cost)]
  have atCost := h k 0
  rw [Nat.zero_add] at atCost
  rcases (Machine.Suspending.mono n cost (by omega)).run (.expr env e, k) s with short | same
  · exact short
  · exact same.trans atCost

/-- For a single identifier, successful BindingInitialization
(#sec-runtime-semantics-bindinginitialization) or PutValue (#sec-putvalue)
takes three steps beyond the RHS: enter the declaration, resume the
binding frame, then return the final completion. -/
theorem declaration (h : Reads s env e cost v) (kind : DeclKind) (x : Name)
    (write : (if kind == .var then writeVar env x v else initVar env x v) s = .ok () t)
    (fuel : Nat) :
    Machine.execStmt fuel env (.decl kind x e) s =
      if cost+3 ≤ fuel then .ok .normal t else .fuel := by
  cases fuel with
  | zero => rfl
  | succ n =>
    change (Machine.run n (.expr env e, [.declStmt env kind x]) >>= Ret.flow?) s = _
    rw [M.bind_apply, readRun h n, ← M.bind_apply]
    cases rem : n-cost with
    | zero => rw [ite_eq_right (by omega)]; rfl
    | succ m =>
      have finish (op : M w Unit) (ok : op s = .ok () t) :
          ((Next.over [] <$> guarded (do op; give (.flow .normal))) >>=
            Machine.run m >>= Ret.flow?) s =
              if cost+3 ≤ n+1 then .ok .normal t else .fuel := by
        simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, ok]
        cases m with
        | zero => rw [ite_eq_right (by omega)]; rfl
        | succ m => rw [ite_eq_left (by omega)]; rfl
      cases kind with
      | var => exact finish (writeVar env x v) write
      | let_ | «const» => exact finish (initVar env x v) write

/-- A successful declaration has one post-state in every admitted world.
PutValue (#sec-putvalue) checks the live mutable destination for a var. -/
def step? (ps : List HostPromise) (s : State World.probe) :
    (u : LinkedUnit) → Option (Σ cost : Nat, {t // ∀ w, HostPromise.Worlds ps w → ∀ d fuel,
      CoreJS.inRegion u.id (Machine.execStmt fuel u.env u.stmt) (linkState w d s) =
        if cost ≤ fuel then .ok .normal (linkState w d t) else .fuel})
  | (id, .decl kind x e, env) => do
    let rhs ← read? ps s env e
    match linked : env.vars.lookup x with
    | none => none
    | some dest =>
      let ⟨live⟩ ← (show Option (PLift (kind = .var → ∃ old, s.cellAt dest = some ⟨some old, true⟩)) from
        if var : kind = .var then
          match s.cellAt dest with
          | some ⟨some old, true⟩ => some ⟨fun _ => ⟨old, rfl⟩⟩
          | _ => none
        else some ⟨fun h => (var h).elim⟩)
      return ⟨rhs.cost+3, {s.assign dest rhs.value with region := 0}, by
        intro w hw d fuel
        let u := {linkState w d s with region := id+1}
        have write : (if kind == .var then writeVar env x rhs.value else initVar env x rhs.value) u =
            .ok () (u.assign dest rhs.value) := by
          cases kind with
          | var =>
            obtain ⟨old, active⟩ := live rfl
            have ready : u.cellAt dest = some ⟨some old, true⟩ := active
            exact MachineWriter.writeLive linked ready rhs.value
          | let_ | «const» => simp only [initVar, linked]; rfl
        have done := declaration (rhs.run w hw d (id+1)) kind x write fuel
        simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, CoreJS.inRegion, modifyState, M.bind_apply]
        rw [done]
        by_cases h : rhs.cost+3 ≤ fuel <;> simp only [h, ↓reduceIte] <;> rfl⟩
  | _ => none

/-- Each unit gets the same fuel budget, so the threshold is the maximum.
Check each read in the state left by earlier declarations. -/
def prefix? (ps : List HostPromise) (s : State World.probe) :
    (us : List LinkedUnit) → Option (Σ cost : Nat, {t // ∀ w, HostPromise.Worlds ps w → ∀ d fuel,
      Machine.runUnits fuel us (linkState w d s) =
        if cost ≤ fuel then .ok () (linkState w d t) else .fuel})
  | [] => some ⟨0, s, by
      intro w hw d fuel
      rw [ite_eq_left (Nat.zero_le fuel)]
      rfl⟩
  | u :: us => do
    let ⟨i, mid, first⟩ ← step? ps s u
    let ⟨j, last, rest⟩ ← prefix? ps mid us
    return ⟨max i j, last, by
      intro w hw d fuel
      obtain ⟨_, _, _⟩ := u
      simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at first
      simp only [Machine.runUnits, M.bind_apply, first w hw d fuel]
      by_cases hi : i ≤ fuel
      · rw [ite_eq_left hi]
        simpa only [Nat.max_le, hi, true_and] using rest w hw d fuel
      · simp [hi, Nat.max_le]⟩

/-- Equal thresholds give equality even when both orders suspend.
Different thresholds suffice only once both orders finish. -/
def checkAt? (ps : List HostPromise) (ready : State World.probe) (cutoff : Nat) (us vs : List LinkedUnit) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d fuel, cutoff ≤ fuel →
      Machine.runUnits fuel us (linkState w d ready) =
        Machine.runUnits fuel vs (linkState w d ready))) := do
  let ⟨i, s, left⟩ ← prefix? ps ready us
  let ⟨j, t, right⟩ ← prefix? ps ready vs
  let ⟨same⟩ ← StateMatch.probe s t
  if compatible : i = j ∨ max i j ≤ cutoff then
    return ⟨by
      intro w hw d fuel ge
      rw [left w hw d, right w hw d, same]
      rcases compatible with rfl | enough
      · rfl
      · rw [ite_eq_left (by omega : i ≤ fuel), ite_eq_left (by omega : j ≤ fuel)]⟩
  else none

/-- Translate the linked schedule's offset to the machine fuel budget. -/
def check? (ps : List HostPromise) (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d m, n ≤ m →
      Machine.runUnits (m+8) us (linkState w d ready) =
        Machine.runUnits (m+8) vs (linkState w d ready))) := do
  let ⟨same⟩ ← checkAt? ps ready (n+8) us vs
  return ⟨fun w hw d m ge => same w hw d (m+8) (Nat.add_le_add_right ge 8)⟩

/-- Reuse the actual checked links and ordered suffix. Only the exchanged
prefix needs a normal witness; the suffix can throw, suspend or stop. -/
def linked? {p q : Program} (ps : List HostPromise) (pair : CheckedProbePair p q) (n : Nat) :
    Except String (PLift (∀ w, HostPromise.Worlds ps w → ∀ d m, n ≤ m →
      beforeJobs w d (m+8) p = beforeJobs w d (m+8) q)) := do
  let us := active pair.before
  let vs := active pair.after
  let count := MachineFamily.exchangeCount us vs
  let ⟨schedule⟩ ← MachineFamily.schedule pair count
  let some ⟨same⟩ := check? ps pair.before.ready n (us.take count) (vs.take count)
    | throw "unsupported stable prefix"
  return ⟨by
    intro w hw d m ge
    have initial : (linkState w d pair.before.ready).region = 0 := schedule.root
    simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d,
      link_from_probe pair.after w d, ← schedule.ready]
    rw [filter_inert (m+6) (unitsOf pair.before.linked) _ initial,
      filter_inert (m+6) (unitsOf pair.after.linked) _ initial]
    change Machine.runUnits (m+8) us _ = Machine.runUnits (m+8) vs _
    rw [← List.take_append_drop count us, ← List.take_append_drop count vs,
      MachineExchange.append, MachineExchange.append, schedule.tail w m, M.bind_apply, M.bind_apply,
      same w hw d m ge]⟩

end EsmSplit.Approaches.Operations.MachineStableSwap

end

module

public import Operations.MachineProjection
public import Operations.MachineWriter
public import EsmSplit.CoreJS.StateMatch

public section

namespace EsmSplit.Approaches.Operations.MachineStableSwap

open CoreJS CoreJS.LinkedBehavior MachineProjection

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
    | some v => return ⟨v, 1, fun _ _ _ _ => Reads.literal lit⟩
    | none =>
      let path ← path? (fun _ => True) s env e
      return ⟨path.value, pathExtra e + 1, fun _ _ _ _ => path.replay _ rfl (fun _ _ => rfl)⟩

open CoreJS.Machine

variable {w : World} {s t : State w} {env : Env} {e : Expr} {cost : Nat} {v : Val}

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
    rw [M.bind_apply, h.run, ← M.bind_apply]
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
      let ⟨write⟩ ← (show Option (PLift (∀ (w : World) (u : State w), u.cellAt dest = s.cellAt dest →
          (if kind == .var then writeVar env x rhs.value else initVar env x rhs.value) u =
            .ok () (u.assign dest rhs.value))) from
        if var : kind = .var then
          match s.cellAt dest with
          | some ⟨some _, true⟩ => some ⟨by
              intro w u live
              subst kind
              exact MachineWriter.writeLive linked live rhs.value⟩
          | _ => none
        else some ⟨by
          intro w u _
          simp only [beq_iff_eq, var, ↓reduceIte, initVar, linked]
          rfl⟩)
      return ⟨rhs.cost+3, {s.assign dest rhs.value with region := 0}, by
        intro w hw d fuel
        have done := declaration (rhs.run w hw d (id+1)) kind x (write w _ rfl) fuel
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

end EsmSplit.Approaches.Operations.MachineStableSwap

end

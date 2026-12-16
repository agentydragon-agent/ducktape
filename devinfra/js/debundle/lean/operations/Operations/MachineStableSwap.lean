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

/-- A successful declaration has one post-state in every admitted world.
PutValue (#sec-putvalue) checks the live mutable destination for a var. -/
def step? (ps : List HostPromise) (s : State World.probe) (n : Nat) :
    (u : LinkedUnit) → Option {t // ∀ w, HostPromise.Worlds ps w → ∀ d,
      CoreJS.inRegion u.id (Machine.execStmt (n+8) u.env u.stmt) (linkState w d s) =
        .ok .normal (linkState w d t)}
  | (id, .decl kind x e, env) => do
    let rhs ← read? ps s env e
    match linked : env.vars.lookup x with
    | none => none
    | some dest =>
      if enough : rhs.cost ≤ n+4 then
        let ⟨live⟩ ← (show Option (PLift (kind = .var → ∃ old, s.cellAt dest = some ⟨some old, true⟩)) from
          if var : kind = .var then
            match s.cellAt dest with
            | some ⟨some old, true⟩ => some ⟨fun _ => ⟨old, rfl⟩⟩
            | _ => none
          else some ⟨fun h => (var h).elim⟩)
        return ⟨{s.assign dest rhs.value with region := 0}, by
          intro w hw d
          have done := (rhs.run w hw d (id+1)).declaration kind x (n+4-rhs.cost)
          rw [show n+4-rhs.cost+3+rhs.cost+1 = n+8 by omega] at done
          simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, CoreJS.inRegion, modifyState, M.bind_apply]
          rw [done]
          cases kind with
          | var =>
            obtain ⟨old, active⟩ := live rfl
            have ready : ({linkState w d s with region := id+1} : State w).cellAt dest =
                some ⟨some old, true⟩ := active
            simp only [BEq.rfl, ↓reduceIte, M.bind_apply, MachineWriter.writeLive linked ready rhs.value]
            rfl
          | let_ | «const» =>
            simp only [initVar, linked]
            rfl⟩
      else none
  | _ => none

/-- Construct a single normal witness at the cutoff. Each read is checked
in the state left by earlier declarations, independently for each order. -/
def prefix? (ps : List HostPromise) (s : State World.probe) (n : Nat) :
    (us : List LinkedUnit) → Option {t // ∀ w, HostPromise.Worlds ps w → ∀ d,
      Machine.runUnits (n+8) us (linkState w d s) = .ok () (linkState w d t)}
  | [] => some ⟨s, fun _ _ _ => rfl⟩
  | u :: us => do
    let ⟨mid, first⟩ ← step? ps s n u
    let ⟨last, rest⟩ ← prefix? ps mid n us
    return ⟨last, by
      intro w hw d
      obtain ⟨_, _, _⟩ := u
      simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at first
      simp only [Machine.runUnits, M.bind_apply, first w hw d, rest w hw d]⟩

/-- Both orders terminate at the same snapshot in all admitted worlds.
A successful bounded run remains identical at every larger bound. -/
def check? (ps : List HostPromise) (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d m, n ≤ m →
      Machine.runUnits (m+8) us (linkState w d ready) =
        Machine.runUnits (m+8) vs (linkState w d ready))) := do
  let ⟨s, left⟩ ← prefix? ps ready n us
  let ⟨t, right⟩ ← prefix? ps ready n vs
  let ⟨same⟩ ← StateMatch.probe s t
  return ⟨by
    intro w hw d m ge
    have le := Nat.add_le_add_right ge 8
    rcases Machine.Suspending.runUnits_le le us (linkState w d ready) with fuel | a
    · rw [left w hw d] at fuel; contradiction
    rcases Machine.Suspending.runUnits_le le vs (linkState w d ready) with fuel | b
    · rw [right w hw d] at fuel; contradiction
    rw [← a, ← b, left w hw d, right w hw d, same]⟩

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

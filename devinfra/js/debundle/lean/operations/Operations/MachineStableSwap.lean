module

public import Operations.MachineProjection
public import Operations.MachineSchedule

public section

namespace EsmSplit.Approaches.Operations.MachineStableSwap

open CoreJS CoreJS.Machine MachineProjection

variable {w : World} {ds : List StableIntrinsic} {base : State World.probe}
  {env : Env} {e : Expr} {a b : LinkedUnit}

/-- A reached snapshot supplies only binding records and heap data. It
supplies no facts about the host, display, pending jobs or continuation. -/
def Agrees (base : State World.probe) (cells : List Addr) (s : State w) : Prop :=
  (∀ c ∈ cells, s.cellAt c = base.cellAt c) ∧ s.heap = base.heap

/-- GetValue (#sec-getvalue) for a direct stable intrinsic, an own data
property on a live binding, or a literal. Seven is the largest RHS cost. -/
structure Read (ds : List StableIntrinsic) (base : State World.probe) (env : Env) (e : Expr) where
  cells : List Addr
  value : Val
  cost : Nat
  bound : cost ≤ 7
  run : ∀ {w} (contract : Contract w), contract.entries = ds →
    ∀ s : State w, Agrees base cells s → Reads s env e cost value

def read? (ds : List StableIntrinsic) (base : State World.probe) (env : Env) :
    (e : Expr) → Option (Read ds base env e)
  | .get (.prim (.globalRef name) []) (.str key) =>
    ds.attach.findSome? fun ⟨d, mem⟩ => do
      let ⟨same⟩ ← d.readMatch (.get (.prim (.globalRef name) []) (.str key))
      let ⟨direct⟩ ← d.directRead?
      return ⟨[], d.property.value.val, 7, by decide, by
        intro w contract entries s _
        rw [same]
        exact Reads.intrinsic (contract.holds d (entries.symm ▸ mem)) direct⟩
  | .get (.var name) (.str (.text key)) => do
    match linked : env.vars.lookup name with
    | some src =>
      match cell : base.cellAt src with
      | some ⟨some (.obj addr), _⟩ =>
        match found : base.objAt addr with
        | some obj =>
          match plain : obj.proxy, field : obj.props.lookup (.str key) with
          | none, some (.data value _ _ _) =>
            return ⟨[src], value, 5, by decide, by
              intro w _ _ s agree
              have current : s.objAt addr = some obj := by
                simp only [State.objAt, agree.2]
                exact found
              have live : readVar env name s = .ok (.obj addr) s := by
                simp only [readVar, linked, getState, M.bind_apply, (agree.1 src (by simp)).trans cell]
                rfl
              exact Reads.member (Reads.named live) fun _ => getProp_ownData _ current plain field⟩
          | _, _ => none
        | none => none
      | _ => none
    | none => none
  | e =>
    match lit : e.literalValue? with
    | some v => some ⟨[], v, 1, by decide, by
        intro w _ _ s _ k n
        cases e <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;>
          subst v <;> rfl⟩
    | none => none

structure Step (ds : List StableIntrinsic) (base : State World.probe) (u : LinkedUnit) where
  cells : List Addr
  dest : Addr
  value : Val
  run : ∀ {w} (contract : Contract w), contract.entries = ds →
    ∀ s : State w, Agrees base cells s → ∀ n,
    CoreJS.inRegion u.id (Machine.execStmt true (n+11) u.env u.stmt) s =
      .ok .normal {s.assign dest value with region := 0}

/-- PutValue (#sec-putvalue) for var observes the target as well as the RHS.
A lexical initialization only needs the RHS footprint. -/
def step? (ds : List StableIntrinsic) (base : State World.probe) :
    (u : LinkedUnit) → Option (Step ds base u)
  | (id, .decl kind x e, env) => do
    let rhs ← read? ds base env e
    match linked : env.vars.lookup x with
    | none => none
    | some dest =>
      let cells := if kind == .var then dest :: rhs.cells else rhs.cells
      let ⟨live⟩ ← (show Option (PLift (kind = .var → ∃ old, base.cellAt dest = some ⟨some old, true⟩)) from
        if var : kind = .var then
          match base.cellAt dest with
          | some ⟨some old, true⟩ => some ⟨fun _ => ⟨old, rfl⟩⟩
          | _ => none
        else some ⟨fun h => (var h).elim⟩)
      return ⟨cells, dest, rhs.value, by
        intro w contract entries s agree n
        let t := {s with region := id+1}
        have keep : Agrees base rhs.cells t := by
          refine ⟨?_, agree.2⟩
          intro c mem
          apply agree.1 c
          unfold cells
          split <;> simp [mem]
        have done := (rhs.run contract entries t keep).declaration kind x (n+7-rhs.cost)
        have := rhs.bound
        rw [show n+7-rhs.cost+3+rhs.cost+1 = n+11 by omega] at done
        simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, CoreJS.inRegion, M.bind_apply, modifyState]
        erw [done]
        cases kind with
        | var =>
          obtain ⟨old, active⟩ := live rfl
          have ready : t.cellAt dest = some ⟨some old, true⟩ :=
            (agree.1 dest (by simp [cells])).trans active
          simp only [BEq.rfl, ↓reduceIte, M.bind_apply, writeVar, linked, getState, ready]
          rfl
        | let_ | «const» =>
          simp only [initVar, linked]
          rfl⟩
  | _ => none

/-- The normal witness is stronger than equality of the two results:
neither order can throw, stop, suspend or exhaust its bound here. -/
def NormalSwap (s : State w) (a b : LinkedUnit) (fuel : Nat) : Prop :=
  ∃ t, Machine.runUnits true fuel [a,b] s = .ok () t ∧
    Machine.runUnits true fuel [b,a] s = .ok () t

theorem commute (left : Step ds base a) (right : Step ds base b)
    (safe : left.dest ≠ right.dest ∧ right.dest ∉ left.cells ∧ left.dest ∉ right.cells)
    (contract : Contract w) (entries : contract.entries = ds)
    (s : State w) (one : Agrees base left.cells s) (two : Agrees base right.cells s) (n : Nat) :
    NormalSwap s a b (n+11) := by
  have kept {cs : List Addr} {c : Addr} (v : Val) (agree : Agrees base cs s) (free : c ∉ cs) :
      Agrees base cs {s.assign c v with region := 0} := by
    refine ⟨fun addr mem => ?_, agree.2⟩
    exact (State.cellAt_assign_other s c v addr (fun h => free (h ▸ mem))).trans (agree.1 addr mem)
  have x := left.run contract entries s one n
  have y := right.run contract entries s two n
  have y' := right.run contract entries _ (kept left.value two safe.2.2) n
  have x' := left.run contract entries _ (kept right.value one safe.2.1) n
  have same :
      {({s.assign left.dest left.value with region := 0}).assign right.dest right.value with region := 0} =
        {({s.assign right.dest right.value with region := 0}).assign left.dest left.value with region := 0} := by
    simpa only [State.assign] using congrArg (fun t : State w => {t with region := 0})
      (s.assign_comm left.dest right.dest left.value right.value safe.1)
  obtain ⟨_, _, _⟩ := a
  obtain ⟨_, _, _⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt] at x y x' y'
  simp only [NormalSwap, Machine.runUnits, M.bind_apply, x, y, y', x']
  rw [same]
  exact ⟨_, rfl, rfl⟩

/-- The checker does not treat the probe's world as evidence. The admitted
world must independently discharge every stable read in the schedule. -/
def check? (ps : List HostPromise) (base : State World.probe) (a b : LinkedUnit) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ s : State w,
      s.cells = base.cells → s.heap = base.heap → ∀ n, NormalSwap s a b (n+11))) := do
  let left ← step? (HostPromise.intrinsics ps) base a
  let right ← step? (HostPromise.intrinsics ps) base b
  if safe : left.dest ≠ right.dest ∧ right.dest ∉ left.cells ∧ left.dest ∉ right.cells then
    return ⟨by
      intro w hw s cells heap n
      have same (cs) : Agrees base cs s :=
        ⟨fun _ _ => by simp only [State.cellAt, cells], heap⟩
      exact commute left right safe ⟨none, _, HostPromise.intrinsics_worlds hw⟩ rfl s (same _) (same _) n⟩
  else none

/-- Apply the swap at the actual reached prefix. A failed prefix is
propagated verbatim. On success both orders must supply a normal witness
at this bound, so the entire suffix sees the same state and pending jobs. -/
theorem inContext (pre tail : List LinkedUnit) (s : State w) (fuel : Nat)
    (gate : ∀ t, Machine.runUnits true fuel pre s = .ok () t → NormalSwap t a b fuel) :
    Machine.runUnits true fuel (pre ++ ([a,b] ++ tail)) s =
      Machine.runUnits true fuel (pre ++ ([b,a] ++ tail)) s := by
  rw [MachineExchange.append, MachineExchange.append fuel pre ([b,a] ++ tail)]
  simp only [M.bind_apply]
  cases ran : Machine.runUnits true fuel pre s with
  | ok result t =>
    cases result
    obtain ⟨u, first, second⟩ := gate t ran
    rw [MachineExchange.append, MachineExchange.append fuel [b,a]]
    simp only [M.bind_apply, first, second]
  | _ => rfl

end EsmSplit.Approaches.Operations.MachineStableSwap

end

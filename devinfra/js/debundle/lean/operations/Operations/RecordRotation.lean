module

public import Operations.ReachedRecord
public import Operations.JointPlacementMachine
public import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.RecordRotation

open CoreJS CoreJS.LinkedBehavior MachineProjection

/-- The destination and all source addresses are resolved in the state in
which the row runs. The indices count machine transitions and evaluator depth. -/
inductive Value (ps : List HostPromise) (s : State World.probe) (a : Addr) (env : Env) :
    Expr → Val → Nat → Nat → Prop where
  | literal {e v} (hit : e.literalValue? = some v) : Value ps s a env e v 1 1
  | field {root key} (f : ReachedRecord.Field s a env root key) :
      Value ps s a env (.get (.var root) (.str (.text key))) f.value 5 2
  | host {entry : StableIntrinsic} (member : entry ∈ HostPromise.intrinsics ps) (direct : entry.DirectRead) :
      Value ps s a env entry.readExpr entry.property.value.val 7 3
  | scale {x : Name} {cell : Addr} {k n : Float} {mutable : Bool}
      (bound : env.vars.lookup x = some cell) (live : s.cellAt cell = some ⟨some (.num n), mutable⟩) :
      Value ps s a env (.binary .mul (.num k) (.var x)) (.num (k*n)) 5 2

def value? (ps : List HostPromise) (s : State World.probe) (a : Addr) (env : Env) :
    (e : Expr) → Option ((v : Val) × (m : Nat) × (depth : Nat) × PLift (Value ps s a env e v m depth))
  | .get (.var root) (.str (.text key)) => do
    let f ← ReachedRecord.field? s a env root key
    return ⟨_,_,_,⟨.field f⟩⟩
  | .get (.prim (.globalRef name) []) (.str key) =>
    (HostPromise.intrinsics ps).attach.findSome? fun ⟨entry, member⟩ => do
      let ⟨same⟩ ← entry.readMatch (.get (.prim (.globalRef name) []) (.str key))
      let ⟨direct⟩ ← entry.directRead?
      return ⟨_,_,_,⟨same.symm ▸ Value.host member direct⟩⟩
  | .binary .mul (.num k) (.var x) => do
    let ⟨cell,bound⟩ ← (env.vars.lookup x).attach
    match live : s.cellAt cell with
    | some ⟨some (.num n), mutable⟩ => return ⟨_,_,_,⟨.scale bound live⟩⟩
    | _ => none
  | e => do
    let ⟨v,hit⟩ ← e.literalValue?.attach
    return ⟨_,_,_,⟨.literal hit⟩⟩

theorem Value.machine {ps s a env e v m depth} (f : Value ps s a env e v m depth)
    (w : World) (hw : HostPromise.Worlds ps w) (d : Display) (id : Nat) :
    Reads {linkState w d s with region := id+1} env e m v := by
  cases f with
  | literal hit => exact Reads.literal hit
  | host member direct => exact Reads.intrinsic (HostPromise.intrinsics_worlds hw _ member) direct
  | field f =>
    obtain ⟨mutable, live⟩ := f.binding
    obtain ⟨o,wr,en,cfg,found,plain,prop⟩ := f.descriptor
    apply Reads.member (x := .obj a) (i := 1)
    · apply Reads.named
      have l : ({linkState w d s with region := id+1} : State w).cellAt f.cell = _ := live
      simp only [readVar, f.linked, M.bind_apply, getState, l]; rfl
    · intro n
      exact getProp_ownData _ found plain prop
  | @scale x cell k n mutable bound live =>
    apply Reads.binary (Reads.literal (a := .num k) rfl) (Reads.named (v := .num n) ?_)
    · intro n; rfl
    · have l : ({linkState w d s with region := id+1} : State w).cellAt cell = _ := live
      simp only [readVar, bound, M.bind_apply, getState, l]; rfl

inductive Rows (ps : List HostPromise) (a : Addr) :
    State World.probe → List LinkedUnit → State World.probe → Nat → Nat → Prop where
  | nil {s} : Rows ps a s [] s 0 0
  | cons {s id env x e dest v m depth us next ticks levels} (bound : env.vars.lookup x = some dest)
      (value : Value ps s a env e v m depth)
      (tail : Rows ps a {s.assign dest v with region := 0} us next ticks levels) :
      Rows ps a s ((id, .decl .const x e, env) :: us) next (max (m+3) ticks) (max (depth+1) levels)

def rows? (ps : List HostPromise) (a : Addr) (s : State World.probe) : (us : List LinkedUnit) →
    Option ((next : State World.probe) × (ticks : Nat) × (levels : Nat) × PLift (Rows ps a s us next ticks levels))
  | [] => some ⟨s,0,0,⟨.nil⟩⟩
  | (id, .decl .const x e, env) :: us => do
    let ⟨dest, bound⟩ ← (env.vars.lookup x).attach
    guard (s.cellAt dest).isSome
    let ⟨v,m,depth,⟨value⟩⟩ ← value? ps s a env e
    let ⟨next,ticks,levels,⟨tail⟩⟩ ← rows? ps a {s.assign dest v with region := 0} us
    return ⟨_,_,_,⟨.cons bound value tail⟩⟩
  | _ => none

private theorem write {env : Env} {s : State w} {e x dest m v id} (bound : env.vars.lookup x = some dest)
    (read : Reads {s with region := id+1} env e m v) (n : Nat) :
    inRegion id (Machine.execStmt n env (.decl .const x e)) s =
      if n < m+3 then .fuel else .ok .normal {s.assign dest v with region := 0} := by
  have finish (k : Nat) : inRegion id (Machine.execStmt (k+1+m+1) env (.decl .const x e)) s =
      if k = 0 then .fuel else .ok .normal {s.assign dest v with region := 0} := by
    have step : Machine.execStmt (k+1+m+1) env (.decl .const x e) {s with region := id+1} =
        (Machine.run (k+1) (.ret (.val v), [.declStmt env .const x]) >>= Machine.Ret.flow?) {s with region := id+1} := by
      change (Machine.run (k+1+m) (.expr env e, [.declStmt env .const x]) >>= Machine.Ret.flow?) _ = _
      rw [M.bind_apply, read, ← M.bind_apply]
    have resume : (Machine.run (k+1) (.ret (.val v), [.declStmt env .const x]) : M w Machine.Ret) =
        ((Machine.Next.over [] <$> Machine.guarded (do initVar env x v; Machine.give (.flow .normal))) >>= Machine.run k) := rfl
    simp only [CoreJS.inRegion, modifyState, M.bind_apply, step, resume, initVar, bound]
    cases k <;> rfl
  by_cases low : n < m+3
  · rw [ite_eq_left low]
    apply Machine.Suspending.unitStep_fuel_of_le (m := 0+1+m+1) (by omega)
    exact finish 0
  · rw [ite_eq_right low, show n = (n-m-2)+1+m+1 by omega, finish, ite_eq_right (by omega)]

theorem Rows.machine {ps a s us next ticks levels} (r : Rows ps a s us next ticks levels)
    (w : World) (hw : HostPromise.Worlds ps w) (d : Display) (fuel : Nat) :
    Machine.runUnits fuel us (linkState w d s) = if fuel < ticks then .fuel else .ok () (linkState w d next) := by
  induction r with
  | nil => simp only [Nat.not_lt_zero, ↓reduceIte]; rfl
  | @cons s id env x e dest v m depth us next ticks levels bound value tail ih =>
    rw [MachinePrefix.runCons _ _ (write bound (value.machine w hw d id) fuel)]
    by_cases short : fuel < m+3
    · simp [short, show fuel < max (m+3) ticks by omega]
    · simp only [short, ↓reduceIte, show (fuel < max (m+3) ticks) ↔ fuel < ticks by omega]
      exact ih

/-- The moved field row and all crossed scalar declarations start after
the same allocation. Check the actual candidate environments after rotating. -/
inductive Comparison (ps : List HostPromise) (s : State World.probe) :
    List LinkedUnit → List LinkedUnit → Prop where
  | rotate {u read peers vs mid a next lm rm le re}
      (prefixRow : ReachedRecord.Built s u mid a)
      (source : Rows ps a mid (read :: peers) next lm le)
      (target : Rows ps a mid (peers ++ [read]) next rm re)
      (machineBounds : lm ≤ 12 ∧ rm ≤ 12) (depths : le ≤ 4 ∧ re ≤ 4)
      (ordered : MachineExchange.Ordered (u :: (peers ++ [read])) vs) :
      Comparison ps s (u :: read :: peers) vs
  | backwards {us vs} (forward : Comparison ps s us vs) : Comparison ps s vs us

private def forward? (ps : List HostPromise) (s : State World.probe) :
    (us vs : List LinkedUnit) → Option (PLift (Comparison ps s us vs))
  | u :: read :: peers, vs => do
    guard (read.stmt matches .decl .const _ (.get (.var _) (.str _)))
    guard (peers.any fun p => p.stmt matches .decl .const _ (.get (.prim (.globalRef _) []) (.str _)))
    let ⟨ordered⟩ ← (MachineExchange.checkOrdered (u :: (peers ++ [read])) vs).toOption
    let ⟨mid, a, ⟨built⟩⟩ ← ReachedRecord.build? s u
    let ⟨left, lm, le, ⟨before⟩⟩ ← rows? ps a mid (read :: peers)
    let ⟨right, rm, re, ⟨afterRows⟩⟩ ← rows? ps a mid (peers ++ [read])
    let ⟨same⟩ ← StateMatch.probe left right
    let .isTrue ticks := (inferInstance : Decidable (lm ≤ 12 ∧ rm ≤ 12)) | none
    let .isTrue depths := (inferInstance : Decidable (le ≤ 4 ∧ re ≤ 4)) | none
    return ⟨.rotate built before (same.symm ▸ afterRows) ticks depths ordered⟩
  | _, _ => none

def compare? (ps : List HostPromise) (s : State World.probe) (us vs : List LinkedUnit) :
    Option (PLift (Comparison ps s us vs)) :=
  forward? ps s us vs <|> (forward? ps s vs us).map fun h => ⟨.backwards h.down⟩

theorem Comparison.machine {ps s us vs} (c : Comparison ps s us vs) :
    MachineFamily.PrefixRuns (HostPromise.Worlds ps) s us vs := by
  induction c with
  | backwards _ ih => exact fun w hw d n => (ih w hw d n).symm
  | @rotate u read peers vs mid a next lm rm le re built source target bounds _ ordered =>
    intro w hw d n
    rw [← ordered.runs w n, MachinePrefix.runCons _ _ (built.machine w d (n+2)),
      MachinePrefix.runCons _ _ (built.machine w d (n+2))]
    by_cases low : n+2 < 12
    · simp only [low, ↓reduceIte]
    · simp only [low, ↓reduceIte, source.machine w hw d, target.machine w hw d,
        show ¬n+2 < lm by omega, show ¬n+2 < rm by omega]

def check? (ps : List HostPromise) (work : MachineFamily.Prepared p q)
    (boundary : Thunk (Option (PLift (MachineFamily.Boundary work.pair)))) :
    Option (JointPlacement.Saved (HostPromise.Worlds ps) work ×
      PLift (Comparison ps work.pair.before.ready work.left work.right)) := do
  let ⟨rows⟩ ← compare? ps work.pair.before.ready work.left work.right
  let saved ← JointPlacement.finishMachineFor _ work boundary rows.machine
  return (saved, ⟨rows⟩)

end EsmSplit.Approaches.Operations.RecordRotation

end

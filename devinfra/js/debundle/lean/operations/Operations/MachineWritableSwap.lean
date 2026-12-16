module

public import Operations.MachineExchange
import Operations.MachineWritable

public section

namespace EsmSplit.Approaches.Operations.MachineWritableSwap

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineExchange

variable {ready : State World.probe} {pre : List LinkedUnit} {a b : LinkedUnit}
    {w : World} {d : Display} {n : Nat} {s : State w}

/-- A literal write after a successful prefix may depend on the reached
destination binding. The other write must preserve that whole binding. -/
private structure WriteAt (ready : State World.probe) (pre : List LinkedUnit) (u : LinkedUnit) where
  cell : Addr
  value : Val
  primitive : ∀ addr, value ≠ .obj addr
  run : ∀ {w : World} {d : Display} {n : Nat} {s : State w},
    Machine.runUnits (n+2) pre (linkState w d ready) = .ok () s →
    ∀ t : State w, t.cellAt cell = s.cellAt cell →
      CoreJS.inRegion u.id (Machine.execStmt (n+2) u.env u.stmt) t =
        if n < 2 then .fuel else .ok .normal {t.assign cell value with region := 0}

/-- A var initializer uses PutValue (#sec-putvalue) on its already
initialized mutable cell. An earlier assignment may change the old value. -/
private def writeAt? (ready : State World.probe) (pre : List LinkedUnit) :
    (u : LinkedUnit) → Option (WriteAt ready pre u)
  | (id, .decl .var x e, env) => do
    match hx : env.vars.lookup x, lit : e.literalValue? with
    | some c, some v =>
      match live : ready.cellAt c with
      | some ⟨some old, true⟩ => do
        let ⟨keep⟩ ← MachineWritable.check c pre
        return ⟨c, v, literalPrimitive lit, by
          intro w d n s ran t same
          have start : (linkState w d ready).cellAt c = some ⟨some old, true⟩ := live
          obtain ⟨value, found⟩ := keep ran start
          let active := {t with region := id+1}
          have ok : active.cellAt c = some ⟨some value, true⟩ := same.trans found
          have read := MachineProjection.Reads.literal (s := active) (env := env) lit
          have enter : Machine.execStmt (n+2) env (.decl .var x e) active =
              (Machine.run n (.ret (.val v), [.declStmt env .var x]) >>= Ret.flow?) active := by
            change (Machine.run (n+1) (.expr env e, [.declStmt env .var x]) >>= Ret.flow?) active = _
            rw [M.bind_apply, read _ n, M.bind_apply]
          dsimp only [active] at enter
          simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, inRegion_result, enter, M.bind_apply]
          match n with
          | 0 => rfl
          | m+1 =>
            have step : Machine.run (m+1) (.ret (.val v), [.declStmt env .var x]) active =
                Machine.run m (.ret (.flow .normal), []) (active.assign c v) := by
              change ((Next.over [] <$> guarded (do writeVar env x v; give (.flow .normal))) >>=
                Machine.run m) active = _
              simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, MachineWriter.writeLive hx ok]
              rfl
            dsimp only [active] at step
            rw [step]
            cases m with
            | zero => rfl
            | succ => rw [ite_eq_right (by omega)]; rfl⟩
      | _ => none
    | _, _ => none
  | u => do
    let x ← MachineExchange.write? u
    return ⟨x.cell, x.value, x.primitive, fun _ t _ => x.run _ _ t⟩

private def WriteAt.effect (x : WriteAt ready pre a)
    (ran : Machine.runUnits (n+4) pre (linkState w d ready) = .ok () s) :
    LocalEffect a (n+4) s :=
  ⟨[x.cell], x.cell, x.value, fun addr h => (x.primitive addr h).elim, fun t agree _ => by
    rw [x.run (n := n+2) ran t (agree x.cell (by simp)), ite_eq_right (by omega)]⟩

private theorem commuteAfter (x : WriteAt ready pre a) (y : WriteAt ready pre b)
    (different : x.cell ≠ y.cell) (tail : List LinkedUnit)
    (ran : Machine.runUnits (n+2) pre (linkState w d ready) = .ok () s) :
    Machine.runUnits (n+2) (a :: b :: tail) s = Machine.runUnits (n+2) (b :: a :: tail) s := by
  by_cases small : n < 2
  · have one := x.run ran s rfl
    have two := y.run ran s rfl
    obtain ⟨_, _, _⟩ := a
    obtain ⟨_, _, _⟩ := b
    simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, ite_eq_left small] at one two
    simp only [Machine.runUnits, M.bind_apply, one, two]
  obtain ⟨k, rfl⟩ : ∃ k, n = k + 2 := ⟨n-2, by omega⟩
  change Machine.runUnits (k+4) ([a,b] ++ tail) s = Machine.runUnits (k+4) ([b,a] ++ tail) s
  have same := commuteIndependent (x.effect (n := k) ran) (y.effect (n := k) ran)
    ⟨different, by simp [WriteAt.effect, Ne.symm different], by simp [WriteAt.effect, different]⟩
  simp only [MachineExchange.append, M.bind_apply, same]

/-- An abrupt prefix is shared. After success each literal may initialize a
lexical binding or write a still-mutable var at a distinct address. -/
def check? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit)
    (tail : List LinkedUnit) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  let x ← writeAt? ready pre a
  let y ← writeAt? ready pre b
  if different : x.cell ≠ y.cell then
    return ⟨by
      intro w d n
      simp only [MachineExchange.append, M.bind_apply]
      cases ran : Machine.runUnits (n+2) pre (linkState w d ready) with
      | ok _ t => exact commuteAfter x y different tail ran
      | _ => rfl⟩
  else none

end EsmSplit.Approaches.Operations.MachineWritableSwap

end

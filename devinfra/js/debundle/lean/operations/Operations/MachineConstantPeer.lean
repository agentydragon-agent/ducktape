module

public import Operations.MachineExchange

public section

namespace EsmSplit.Approaches.Operations.MachineConstantPeer

open CoreJS CoreJS.Machine MachineExchange

variable {w : World} {s : State w} {src fn dest : Addr} {v : Float}
  {env : Env} {x f : Name} {P : (w : World) → State w → Prop} {b : LinkedUnit} {i : Nat}

/-- The [Call](https://tc39.es/ecma262/#sec-call) premise exposes only the
callee's binding and object. Once it returns, the ordinary literal declaration
law supplies [BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization).
The peer may copy the callee but cannot change its binding or observe the result. -/
theorem commute (id : Nat) (y : Write P b i) (reached : P w s)
    (linked : env.vars.lookup x = some dest)
    (call : ∀ (fuel : Nat) (t : State w), t.cellAt src = s.cellAt src → t.objAt fn = s.objAt fn →
      Machine.execStmt fuel env (.decl .const x (.call (.var f) [])) t =
        if fuel < 13 then .fuel else Machine.execStmt fuel env (.decl .const x (.num v)) t)
    (safe : y.cell ≠ src ∧ dest ≠ y.cell ∧ dest ∉ y.reads) (n : Nat) :
    Machine.runUnits (n+2) [(id, .decl .const x (.call (.var f) []), env), b] s =
      Machine.runUnits (n+2) [b, (id, .decl .const x (.call (.var f) []), env)] s := by
  let stmt := Stmt.decl .const x (.call (.var f) [])
  have step (t : State w) (cell : t.cellAt src = s.cellAt src) (heap : t.heap = s.heap) :
      inRegion id (Machine.execStmt (n+2) env stmt) t =
        if n+2 < 13 then .fuel else .ok .normal {t.assign dest (.num v) with region := 0} := by
    have obj : t.objAt fn = s.objAt fn := by simp only [State.objAt, heap]
    let active := {t with region := id+1}
    unfold stmt
    rw [inRegion_result, call (n+2) active cell obj]
    by_cases low : n+2 < 13
    · simp only [low, ↓reduceIte]
    have write := MachineUniform.store (s := active) linked (kind := .const) (by intro h; cases h) (.num v)
    have done := MachineDeclaration.complete (e := .num v) (cost := 1) (fun _ _ => rfl) write (n+2)
    rw [ite_eq_right low, done, ite_eq_right (by omega), ite_eq_right low]
    rfl
  have states :
      {({s.assign dest (.num v) with region := 0}).assign y.cell (y.value s reached) with region := 0} =
        {({s.assign y.cell (y.value s reached) with region := 0}).assign dest (.num v) with region := 0} := by
    simpa only [State.assign] using
      congrArg (fun t : State w => {t with region := 0})
        (s.assign_comm dest y.cell (.num v) (y.value s reached) safe.2.1)
  have first := step s rfl rfl
  have second := y.run reached n s (.refl _ _)
  have afterWrite := step {s.assign y.cell (y.value s reached) with region := 0}
    (State.cellAt_assign_other s _ _ _ (Ne.symm safe.1)) rfl
  have afterCall := y.run reached n {s.assign dest (.num v) with region := 0}
    (fun c mem => State.cellAt_assign_other s _ _ c
      (fun eq => (show dest ∉ y.cell :: y.reads by simp [safe.2.1, safe.2.2]) (eq ▸ mem)))
  obtain ⟨_, _, _⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt] at second afterCall
  unfold stmt at first afterWrite
  by_cases left : n+2 < 13 <;> by_cases right : n < i+1 <;>
    simp only [Machine.runUnits, M.bind_apply, first, second, afterCall, afterWrite, left, right,
      ↓reduceIte, states]

end EsmSplit.Approaches.Operations.MachineConstantPeer

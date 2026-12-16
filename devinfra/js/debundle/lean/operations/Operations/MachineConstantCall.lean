module

public import Operations.MachineDeclaration
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) on a
previously checked nullary closure. The machine can start in any region,
including the active unit's region. At thirteen ticks the literal
declaration determines the outcome, including a throwing store. -/
theorem SharedPrefix.Constant.run {s : State World.probe} {env : Env} {f : Name}
    (call : SharedPrefix.Constant s env f) {w : World} (t : State w)
    (cell : t.cellAt call.src = s.cellAt call.src) (obj : t.objAt call.fn = s.objAt call.fn)
    (kind : DeclKind) (x : Name) (fuel : Nat) :
    Machine.execStmt fuel env (.decl kind x (.call (.var f) [])) t =
      if fuel < 13 then .fuel else Machine.execStmt fuel env (.decl kind x (.num call.value)) t := by
  have boundary := call.boundary t cell obj kind x
  by_cases low : fuel < 13
  · let stmt := Stmt.decl kind x (.call (.var f) [])
    have short : Machine.execStmt 12 env stmt t = .fuel := (boundary 0).trans (ite_eq_left rfl)
    have mono : (Machine.execStmt fuel env stmt : M w Flow) ⊑ Machine.execStmt 12 env stmt :=
      M.le_bind ((Suspending.mono fuel 12 (by omega)).run _) (fun _ => M.le_refl _)
    rw [ite_eq_left low]
    exact (mono t).elim id (·.trans short)
  · have same := boundary (fuel-12)
    rw [ite_eq_right (show fuel-12 ≠ 0 by omega), show fuel-12+12 = fuel by omega] at same
    exact same.trans (ite_eq_right low).symm

namespace MachineConstantCall

/-- Once the nested [Call](https://tc39.es/ecma262/#sec-call) has enough
fuel, the declaration behaves exactly like the returned literal at the
same budget. Reuse its binding check, including failed var assignments. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.call (.var f) []), env) => do
    let call ← SharedPrefix.constant? s env f
    let literal ← MachineDeclaration.budget? s id env kind x (.num call.value) 1 (.num call.value)
      {s with region := id+1} (fun _ _ _ _ => rfl)
    return ⟨max 13 literal.threshold, literal.next, by
      intro fuel w _ d
      simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt]
      have same := call.run {linkState w d s with region := id+1} rfl rfl kind x fuel
      rw [inRegion_result, same]
      by_cases low : fuel < 13
      · rw [ite_eq_left low, ite_eq_left (show fuel < max 13 literal.threshold by omega)]
      · have done := literal.run fuel w trivial d
        simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result] at done
        rw [ite_eq_right low, done]
        simp only [show (fuel < max 13 literal.threshold) ↔ fuel < literal.threshold by omega]⟩
  | _ => none

end MachineConstantCall

end EsmSplit.Approaches.Operations

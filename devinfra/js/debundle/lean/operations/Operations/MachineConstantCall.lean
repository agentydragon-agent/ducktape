module

public import Operations.MachineDeclaration
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.MachineConstantCall

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

/-- Once the nested [Call](https://tc39.es/ecma262/#sec-call) has enough
fuel, the declaration behaves exactly like the returned literal at the
same budget. Reuse its binding check, including failed var assignments. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.call (.var f) []), env) => do
    let ⟨value, call⟩ ← SharedPrefix.constant? s env f
    let literal ← MachineDeclaration.budget? s id env kind x (.num value) 1 (.num value)
      {s with region := id+1} (fun _ _ _ _ => rfl)
    return ⟨max 13 literal.threshold, literal.next, by
      intro fuel w _ d
      simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt]
      let stmt := Stmt.decl kind x (.call (.var f) [])
      let localState := {linkState w d s with region := id+1}
      by_cases low : fuel < 13
      · have short : Machine.execStmt 12 env stmt localState = .fuel :=
          (call w d id kind x 0).trans (ite_eq_left rfl)
        have mono : (Machine.execStmt fuel env stmt : M w Flow) ⊑ Machine.execStmt 12 env stmt :=
          M.le_bind ((Suspending.mono fuel 12 (by omega)).run _) (fun _ => M.le_refl _)
        have out : Machine.execStmt fuel env stmt localState = .fuel :=
          (mono localState).elim (fun h => h) (·.trans short)
        rw [ite_eq_left (show fuel < max 13 literal.threshold by omega), inRegion_result, out]
      · have same := call w d id kind x (fuel-12)
        rw [ite_eq_right (show fuel-12 ≠ 0 by omega), show fuel-12+12 = fuel by omega] at same
        have done := literal.run fuel w trivial d
        simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result] at done
        rw [inRegion_result, same, done]
        simp only [show (fuel < max 13 literal.threshold) ↔ fuel < literal.threshold by omega]⟩
  | _ => none

end EsmSplit.Approaches.Operations.MachineConstantCall

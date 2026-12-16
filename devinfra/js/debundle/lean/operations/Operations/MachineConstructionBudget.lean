module

public import Operations.MachineConstruction
public import Operations.MachineDeclaration
public import Operations.MachineProjection
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.MachineConstruction

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineDeclaration

variable {w : World} {s : State World.probe} {d : Display} {t : State w} {text : JSString} {data : RegExpData}

/-- A successful parameter allocation and construction fix the entire
post-state. The factory exhausts its own call budget at 26 ticks even
though the enclosing declaration would have enough time to finish. -/
theorem factoryBudget {env : Env} {f : Name} {v : Val} {final : State w}
    (factory : Factory s env f) (read : Native w) (valid : regexpConstructorData [.str text] = .ok data)
    (made : RegExpFactory.allocate text data (linkState w d s) = .ok v t) (kind : DeclKind) (x : Name)
    (stored : (if kind == .var then writeVar env x v else initVar env x v) t = .ok () final)
    (fuel : Nat) :
    Machine.execStmt fuel env (.decl kind x (.call (.var f) [.str text])) (linkState w d s) =
      if fuel < 27 then .fuel else .ok .normal final := by
  have atBound := fun n => factory.run (t := linkState w d s) rfl rfl read valid kind x n
  by_cases low : fuel < 27
  · have mono : (Machine.execStmt fuel env (.decl kind x (.call (.var f) [.str text])) : M w Flow) ⊑
        Machine.execStmt 26 env (.decl kind x (.call (.var f) [.str text])) :=
      M.le_bind ((Suspending.mono fuel 26 (by omega)).run _) (fun _ => M.le_refl _)
    rw [ite_eq_left low]
    refine (mono (linkState w d s)).elim id fun less => less.trans ?_
    rw [atBound 0, M.bind_apply, made]
    rfl
  · rw [ite_eq_right low, show fuel = fuel-27+1+26 by omega, atBound]
    simp only [M.bind_apply, made, Nat.succ_ne_zero, ↓reduceIte, stored]
    rfl

/-- [RegExp ( pattern, flags )](https://tc39.es/ecma262/#sec-regexp-pattern-flags)
for one validated primitive string with flags omitted. Only a certified
global read licenses Construct. A factory must still be the ordinary
closure resolved in the current prefix, with its parameter passed directly. -/
def budget? (ps : List HostPromise) (s : State World.probe) :
    (u : LinkedUnit) → Option (BudgetFor (HostPromise.Worlds ps) s u)
  | (id, .decl kind x (.new (.prim (.globalRef "RegExp") []) [.str text]), env) => do
    let ⟨read⟩ ← MachineProjection.constructorRead? ps
    match valid : regexpConstructorData [.str text] with
    | .error _ => none
    | .ok data =>
      match made : alloc (regexpObject data) {s with region := id+1} with
      | .ok a t =>
        budgetFor? (HostPromise.Worlds ps) s id env kind x _ 11 (.obj a) t fun w hw d =>
          expression ((read w hw).readObservedRef_eq_pure (by decide)) valid (alloc_from_probe made w d) env
      | _ => none
  | (id, .decl kind x (.call (.var f) [.str text]), env) => do
    let ⟨read⟩ ← MachineProjection.constructorRead? ps
    let active := {s with region := id+1}
    let factory ← factory? active env f
    match valid : regexpConstructorData [.str text] with
    | .error _ => none
    | .ok data =>
      match cell : newCell ⟨some (.str text), true⟩ active with
      | .ok _ u =>
        match made : alloc (regexpObject data) u with
        | .ok a t =>
          budgetFromRun? (HostPromise.Worlds ps) s id env kind x _ 27 (.obj a) t fun w hw d _ stored => by
            have built : RegExpFactory.allocate text data (linkState w d active) = .ok (.obj a) (linkState w d t) := by
              simp only [RegExpFactory.allocate, M.bind_apply, newCell_from_probe cell, alloc_from_probe made]
              rfl
            exact factoryBudget factory ((read w hw).readObservedRef_eq_pure (by decide)) valid built kind x stored
        | _ => none
      | _ => none
  | _ => none

end EsmSplit.Approaches.Operations.MachineConstruction

end

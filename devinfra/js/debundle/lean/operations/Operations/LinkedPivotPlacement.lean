module

public import Operations.LinkedPivotRead
public import Operations.MachineObject
public import Operations.MachineSchedule
public import EsmSplit.CoreJS.ExchangeScript

public section

namespace EsmSplit.Approaches.Operations.LinkedPivotPlacement

open CoreJS CoreJS.LinkedBehavior

/-- Both branches use the budget for the actual allocation at the reached
state. Object properties carry their operand proof from the same walk. -/
private def allocation? (s : State World.probe) (id : Nat) (env : Env) (name : Name) :
    (e : Expr) → Option {b : MachineDeclaration.Budget s (id, .decl .const name e, env) //
      ∀ w, MachineRegion.Operand w (id+1) (fun _ => False) env e}
  | .regexp data => do
    let budget ← MachineDeclaration.literalObject? s (id, .decl .const name (.regexp data), env)
    return ⟨budget, fun _ => MachineRegion.Operand.regexp data⟩
  | .obj ps => MachineObject.budget? s id .const name ps env
  | _ => none

/-- Interpret one actual script position. The prefix budget determines the
binding read at that position. Reads of the moved region may see a different
binding value or a temporal dead zone, even at the same spelling. -/
private def step? (ready : State World.probe) (pre : List LinkedUnit) :
    (a b : LinkedUnit) → (tail : List LinkedUnit) → Option (PLift
      (MachineFamily.PrefixRuns (fun _ => True) ready (pre ++ a :: b :: tail) (pre ++ b :: a :: tail)))
  | (peer, .expr (.var x), reader), (id, .decl .const name e, env), tail => do
    let pivot : LinkedUnit := (id, .decl .const name e, env)
    if owned : localPivotOk pivot then
      let ⟨c, bound⟩ ← (reader.vars.lookup x).attach
      if away : c.region ≠ id+1 then
        let prefixBudget ← MachinePrefix.prefixBudget? ready pre false
        match live : prefixBudget.next.cellAt c with
        | some ⟨some _, _⟩ =>
          let ⟨budget, operand⟩ ← allocation? prefixBudget.next id env name e
          return ⟨fun w _ d n => LinkedPivotRead.crossApart (worlds := fun _ => True)
            (w := w) trivial d owned away budget (operand w)
            bound live (n+2) (fun mid run => by
              rw [prefixBudget.run] at run
              split at run <;> cases run
              rfl) tail⟩
        | _ => none
      else none
    else none
  | _, _, _ => none

/-- Replay the supplied singleton exchange. The result concerns the actual
target only after checking its order, statements and lexical captures. -/
def compare? (ready : State World.probe) (us vs : List LinkedUnit) (script : Option (List Nat)) :
    Option (PLift (MachineFamily.PrefixRuns (fun _ => True) ready us vs)) := do
  let some [i] := script | none
  let ⟨pre, a, b, tail, cut⟩ ← ExchangeScript.position? us i
  let ⟨swap⟩ ← step? ready pre a b tail
  let ⟨ordered⟩ ← (MachineExchange.checkOrdered (pre ++ b :: a :: tail) vs).toOption
  return ⟨fun w hw d n => by
    rw [cut]
    exact (swap w hw d n).trans (congrFun (ordered.runs w n) _)⟩

end EsmSplit.Approaches.Operations.LinkedPivotPlacement

end

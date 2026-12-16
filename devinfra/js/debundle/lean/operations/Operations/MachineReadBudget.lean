module

public import Operations.MachineDeclaration
import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachineReadBudget

open CoreJS CoreJS.LinkedBehavior MachineProjection

private structure Calculation (s : State World.probe) (env : Env) (e : Expr) where
  value : Val
  cost : Nat
  run : ∀ w d, Reads (linkState w d s) env e cost value

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
restricted to successful Number results with no object conversion. Such a
result is independent of the world's host object identities. Read operands
from the current linked cells and own data properties in evaluation order. -/
private def calculate? (s : State World.probe) (env : Env) :
    (e : Expr) → Option (Calculation s env e)
  | .binary op left right => do
    let a ← calculate? s env left
    let b ← calculate? s env right
    if direct : objectAddition op a.value b.value = false then
      match hit : binop op a.value b.value with
      | .ok (.num n) =>
        return ⟨.num n, 1 + b.cost + 1 + a.cost + 1, fun w d =>
          Reads.binary (a.run w d) (b.run w d) fun _ => by
            simp only [applyBinary, direct, Bool.false_eq_true, ↓reduceIte, binop_numericResult hit w.hostObject]
            rfl⟩
      | _ => none
    else none
  | e => do
    match lit : e.literalValue? with
    | some v => return ⟨v, 1, fun _ _ => Reads.literal lit⟩
    | none =>
      let path ← path? (fun _ => True) s env e
      return ⟨path.value, pathExtra e + 1, fun _ _ => path.replay _ rfl fun _ _ => rfl⟩

/-- The initializer preserves the active region until the declaration stores its result. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x e, env) => do
    let active := {s with region := id+1}
    let rhs ← calculate? active env e
    MachineDeclaration.budget? s id env kind x e rhs.cost rhs.value active fun w d k n => rhs.run w d k n
  | _ => none

end EsmSplit.Approaches.Operations.MachineReadBudget

end

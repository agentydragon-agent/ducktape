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

/-- Truthiness is world-independent for modeled values except host values,
whose HTMLDDA status comes from the active world. Internal error values also
stay outside this alias rule. -/
private def fixedTruthiness? (v : Val) :
    Option { b : Bool // ∀ hostObject, toBoolean v hostObject = .ok b } :=
  match v with
  | .undef | .null => some ⟨false, by intro; rfl⟩
  | .bool b => some ⟨b, by intro; rfl⟩
  | .bigint n => some ⟨n != 0, by intro; rfl⟩
  | .num n => some ⟨!(n == 0.0 || n.isNaN), by intro; rfl⟩
  | .str value => some ⟨!value.isEmpty, by intro; rfl⟩
  | .symbol _ | .obj _ => some ⟨true, by intro; rfl⟩
  | .host _ | .error .. => none

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
restricted to successful Number results with no object conversion. Such a
result is independent of the world's host object identities. Read operands
from the current linked cells and own data properties in evaluation order. -/
private def calculate? (s : State World.probe) (env : Env) :
    (e : Expr) → Option (Calculation s env e)
  | .unary op arg => do
    let x ← calculate? s env arg
    let ⟨v, step⟩ ← unary? s op x.value
    return ⟨v, x.cost + 2, fun w d => step (x.run w d)⟩
  | .binary op left right => do
    let a ← calculate? s env left
    let b ← calculate? s env right
    if direct : objectAddition op a.value b.value = false then
      match hit : binop op a.value b.value with
      | .ok (.num n) =>
        return ⟨.num n, 1 + b.cost + 1 + a.cost + 1, fun w d =>
          Reads.directBinary (a.run w d) (b.run w d) direct (binop_numericResult hit w.hostObject)⟩
      | _ => none
    else none
  | .cond test yes no => do
    let condition ← calculate? s env test
    match fixedTruthiness? condition.value with
    | none => none
    | some ⟨true, truth⟩ => do
      let arm ← calculate? s env yes
      return ⟨arm.value, condition.cost + arm.cost + 2, fun w d =>
        Reads.conditionalTrue (condition.run w d) (arm.run w d) (truth w.hostObject)⟩
    | some ⟨false, truth⟩ => do
      let arm ← calculate? s env no
      return ⟨arm.value, condition.cost + arm.cost + 2, fun w d =>
        Reads.conditionalFalse (condition.run w d) (arm.run w d) (truth w.hostObject)⟩
  | e => do
    match lit : e.literalValue? with
    | some v => return ⟨v, 1, fun _ _ => Reads.literal lit⟩
    | none =>
      let path ← path? (fun _ => True) s env e
      return ⟨path.value, pathExtra e + 1, fun _ _ => path.replay _ rfl fun _ _ => rfl⟩

def initializer? (s : State World.probe) (env : Env) (e : Expr) :
    Option (MachineDeclaration.Initializer s env e) := do
  let rhs ← calculate? s env e
  return ⟨rhs.cost, rhs.value, s, fun w d => rhs.run w d⟩

def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x e, env) =>
    MachineDeclaration.fromInitializer? s id env kind x e fun active => initializer? active env e
  | _ => none

end EsmSplit.Approaches.Operations.MachineReadBudget

end

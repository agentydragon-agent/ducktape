module

public import Operations.MachineDeclaration
public import Operations.MachineRead

public section

namespace EsmSplit.Approaches.Operations.MachineReadBudget

open CoreJS CoreJS.LinkedBehavior MachineProjection

/-- A calculation can be valid for every presentation of a linked state,
or for every state reached after an arbitrary prefix. -/
structure Calculation {α : World → Type} (states : ∀ w, α w → State w) (env : Env) (e : Expr) where
  value : Val
  cost : Nat
  run : ∀ w d, Reads (states w d) env e cost value

/-- [ToBoolean](https://tc39.es/ecma262/#sec-toboolean) with no host observations.
In particular a host value may have [[IsHTMLDDA]] and is not decided here. -/
private theorem truth {v : Val} {b : Bool} (ok : toBoolean v = .ok b) (w : World) :
    toBoolean v w.hostObject = .ok b := by
  cases v <;> first | exact ok | cases ok

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
restricted to successful Number results with no object conversion. Such a
result is independent of the world's host object identities. Read operands
from the current linked cells and own data properties in evaluation order. -/
private def calculate? {α : World → Type} (s : State World.probe) (env : Env)
    (states : ∀ w, α w → State w) (read : (e : Expr) → Option (Calculation states env e)) :
    (e : Expr) → Option (Calculation states env e)
  | .unary op arg => do
    let x ← calculate? s env states read arg
    let ⟨v, step⟩ ← unary? s op x.value
    return ⟨v, x.cost + 2, fun w d => step (x.run w d)⟩
  | .binary op left right => do
    let a ← calculate? s env states read left
    let b ← calculate? s env states read right
    if direct : objectAddition op a.value b.value = false then
      match hit : binop op a.value b.value with
      | .ok (.num n) =>
        return ⟨.num n, 1 + b.cost + 1 + a.cost + 1, fun w d =>
          Reads.directBinary (a.run w d) (b.run w d) direct (binop_numericResult hit w.hostObject)⟩
      | _ => none
    else none
  | .cond test yes no => do
    let condition ← calculate? s env states read test
    match hit : toBoolean condition.value with
    | .error _ => none
    | .ok true => do
      let arm ← calculate? s env states read yes
      return ⟨arm.value, condition.cost + arm.cost + 2, fun w d =>
        Reads.conditionalTrue (condition.run w d) (arm.run w d) (truth hit w)⟩
    | .ok false => do
      let arm ← calculate? s env states read no
      return ⟨arm.value, condition.cost + arm.cost + 2, fun w d =>
        Reads.conditionalFalse (condition.run w d) (arm.run w d) (truth hit w)⟩
  | .seq left right => do
    let first ← calculate? s env states read left
    let second ← calculate? s env states read right
    return ⟨second.value, first.cost + second.cost + 2, fun w d =>
      Reads.sequence (first.run w d) (second.run w d)⟩
  | e => do
    match lit : e.literalValue? with
    | some v => return ⟨v, 1, fun _ _ => Reads.literal lit⟩
    | none => read e

/-- Without a linked read, neither the result nor the cost depends on the
state left by earlier calls. The probe only selects a checked unary rule. -/
def closed? (s : State World.probe) (env : Env) (e : Expr) :
    Option (Calculation (α := State) (fun _ t => t) env e) :=
  calculate? s env _ (fun _ => none) e

open CoreJS.Machine MachineDeclaration

private def linked? (s : State World.probe) (env : Env) (e : Expr) :
    Option (Calculation (α := fun _ => Display) (fun w d => linkState w d s) env e) :=
  calculate? (α := fun _ => Display) s env (fun w d => linkState w d s) (fun operand => do
    let path ← path? (fun _ => True) s env operand
    return ⟨path.value, pathExtra operand + 1, fun _ _ => path.replay _ rfl fun _ _ => rfl⟩) e

/-- [IfStatement: Evaluation](https://tc39.es/ecma262/#sec-if-statement-runtime-semantics-evaluation).
A state-preserving test runs between entry and the iteTest transition. The
chosen statement inherits the unit's region and all remaining fuel. -/
private def choose {s : State World.probe} {id : Nat} {env : Env} {test : Expr}
    {yes no : Stmt} {b : Bool} (read : Calculation (α := fun _ => Display) (fun w d => linkState w d {s with region := id+1}) env test)
    (ok : toBoolean read.value = .ok b)
    (arm : Budget s (id, if b then yes else no, env)) :
    Budget s (id, .ite test yes no, env) :=
  ⟨read.cost + 2 + arm.threshold, arm.next, by
    intro fuel w hw d
    simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result, Machine.execStmt, M.bind_apply]
    cases fuel with
    | zero => rw [ite_eq_left (by omega)]; rfl
    | succ n =>
      let active := linkState w d {s with region := id+1}
      have start : Machine.run (n+1) (.stmt env (.ite test yes no), []) active =
          Machine.run (n-read.cost) (.ret (.val read.value), [.iteTest env yes no]) active :=
        (read.run w d).run _ n
      rw [show ({linkState w d s with region := id+1} : State w) = active from rfl, start]
      cases remaining : n-read.cost with
      | zero => rw [ite_eq_left (by omega)]; rfl
      | succ k =>
        have take : Machine.run (k+1) (.ret (.val read.value), [.iteTest env yes no]) active =
            Machine.run k (.stmt env (if b then yes else no), []) active := by
          change ((Next.over [] <$> guarded (do
            if ← lift (toBoolean read.value w.hostObject) then pure (.stmt env yes, [])
            else pure (.stmt env no, []))) >>= Machine.run k) active = _
          cases b <;> simpa using
            selectedBranch (truth ok w) (.stmt env yes) (.stmt env no) [] k active
        rw [take]
        simp only [show (n+1 < read.cost+2+arm.threshold) ↔ k < arm.threshold by omega]
        have finished := arm.run k w hw d
        simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result,
          Machine.execStmt, M.bind_apply] at finished
        exact finished⟩

/-- Descend only into the selected arm. Reuse the ordinary unit checker
with the same linked environment, identity and input state. -/
def withIf? (s : State World.probe) (leaf : (u : LinkedUnit) → Option (Budget s u))
    (id : Nat) (env : Env) : (stmt : Stmt) → Option (Budget s (id, stmt, env))
  | .ite test yes no => do
    let read ← linked? {s with region := id+1} env test
    match ok : toBoolean read.value with
    | .ok true => return choose read ok (← withIf? s leaf id env yes)
    | .ok false => return choose read ok (← withIf? s leaf id env no)
    | .error _ => none
  | stmt => leaf (id, stmt, env)

def initializer? (s : State World.probe) (env : Env) (e : Expr) :
    Option (MachineDeclaration.Initializer s env e) := do
  let rhs ← linked? s env e
  return ⟨rhs.cost, rhs.value, s, fun w d => rhs.run w d⟩

def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x e, env) =>
    MachineDeclaration.fromInitializer? s id env kind x e fun active => initializer? active env e
  | _ => none

end EsmSplit.Approaches.Operations.MachineReadBudget

end

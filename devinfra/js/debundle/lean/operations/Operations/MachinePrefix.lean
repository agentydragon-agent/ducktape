module

public import Operations.MachineArrowCall
public import Operations.MachineReadBudget
public import Operations.MachineRegExpLiteral
public import Operations.MachineConstantCall
public import Operations.MachineConstructionBudget
public import Operations.MachinePlainObject
public import Operations.MachineClosureStep
public import Operations.MachineDenseSpread
public import EsmSplit.CoreJS.StateMatch
import Operations.MachineWriter

public section

namespace EsmSplit.Approaches.Operations.MachinePrefix

open CoreJS CoreJS.LinkedBehavior MachineDeclaration MachineProjection

/-- [PutValue](https://tc39.es/ecma262/#sec-putvalue) for a literal
assignment statement. Resolve the name in the unit's environment: the
destination can belong to an earlier unit. Four ticks reach the literal,
one evaluates it, and three store, discard and return. -/
private def assignment? (s : State World.probe) : (u : LinkedUnit) → Option (Budget s u)
  | (id, .expr (.assign (.var x) e), env) => do
    let some ⟨v, lit⟩ := e.literalValue?.attach | none
    let some ⟨dst, linked⟩ := (env.vars.lookup x).attach | none
    match live : s.cellAt dst with
    | some ⟨some old, true⟩ =>
      return ⟨8, {s.assign dst v with region := 0}, by
        intro fuel w _ d
        simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result,
          Machine.execStmt, M.bind_apply]
        let active := {linkState w d s with region := id+1}
        have cell : active.cellAt dst = some ⟨some old, true⟩ := live
        match fuel with
        | 0 | 1 | 2 | 3 | 4 => rfl
        | n + 5 =>
          have read : Machine.run (n+5) (.stmt env (.expr (.assign (.var x) e)), []) active =
              Machine.run n (.ret (.val v), [.assignPut env (.name x), .exprStmt]) active :=
            Reads.literal (s := active) (env := env) lit _ n
          rw [read]
          cases n with
          | zero => rfl
          | succ n =>
            rw [MachineWriter.put linked cell v _ n]
            match n with
            | 0 | 1 => rfl
            | n+2 => rw [ite_eq_right (by omega)]; rfl⟩
    | _ => none
  | _ => none

private def leafBudget? (s : State World.probe) (u : LinkedUnit) : Option (Budget s u) :=
  assignment? s u <|> MachineReadBudget.check? s u <|> MachineClosureStep.check? s u <|>
    MachineConstantCall.check? s u <|> MachineArrowCall.check? s u <|>
    MachinePlainObject.budget? s u <|> MachineRegExpLiteral.check? s u <|> MachineDenseSpread.arrayBudget? s u

def unitBudget? (s : State World.probe) (u : LinkedUnit) : Option (Budget s u) :=
  MachineReadBudget.withIf? s (leafBudget? s) u.id u.env u.stmt

def prefixStep? (s : State World.probe) (n : Nat) (u : LinkedUnit) :
    Option {next // SharedPrefix.Step s n u.id u.env u.stmt next} :=
  (unitBudget? s u).bind (·.prefixStep? n)

def checkPrefix? := SharedPrefix.checkWith? prefixStep?

/-- Discarded scalar literals are also in the closed grammar. All array
reads, iterator checks and allocations use the machine exchange proof. -/
def denseStep? (s : State World.probe) (n : Nat) (u : LinkedUnit) :
    Option {next // SharedPrefix.Step s n u.id u.env u.stmt next} :=
  match u with
  | (_, .expr (.str _), _) | (_, .expr (.num _), _) =>
    some ⟨{s with region := 0}, by intro w d; rfl⟩
  | unit => prefixStep? s n unit

/-- Each statement starts with the same fuel. The first short statement
exhausts the prefix; otherwise the next statement sees its post-state. -/
structure PrefixBudget (worlds : World → Prop) (s : State World.probe) (us : List LinkedUnit) where
  threshold : Nat
  next : State World.probe
  run : ∀ fuel w, worlds w → ∀ d, Machine.runUnits fuel us (linkState w d s) =
    if fuel < threshold then .fuel else .ok () (linkState w d next)

variable {worlds : World → Prop}

abbrev Step (worlds : World → Prop) :=
  (s : State World.probe) → (u : LinkedUnit) → Option (BudgetFor worlds s u)

/-- An intrinsic property read requires a matching descriptor. A constructor
read, including one inside a factory, needs the stable binding observation.
Both execute the reads and store the result at the original address. -/
def admitted (ps : List HostPromise) : Step (HostPromise.Worlds ps)
  | s, (id, .decl kind x (.get (.prim (.globalRef name) []) (.str key)), env) =>
    (HostPromise.intrinsics ps).attach.findSome? fun ⟨desc, mem⟩ => do
      let e := Expr.get (.prim (.globalRef name) []) (.str key)
      let ⟨same⟩ ← desc.readMatch e
      let ⟨direct⟩ ← desc.directRead?
      budgetFor? (HostPromise.Worlds ps) s id env kind x e 7 desc.property.value.val
        {s with region := id+1} fun w hw d => by
          rw [same]
          exact Reads.intrinsic (HostPromise.intrinsics_worlds hw desc mem) direct
  | s, u => (unitBudget? s u).map (·.restrict _) <|> MachineConstruction.budget? ps s u

def prefixBudgetWith? (step : Step worlds)
    (s : State World.probe) : (us : List LinkedUnit) → Option (PrefixBudget worlds s us)
  | [] => some ⟨0, s, by intro fuel w hw d; rw [ite_eq_right (Nat.not_lt_zero fuel)]; rfl⟩
  | u :: us => do
    let first ← step s u
    let rest ← prefixBudgetWith? step first.next us
    return ⟨max first.threshold rest.threshold, rest.next, by
      intro fuel w hw d
      rw [Machine.runUnits, M.bind_apply, first.run fuel w hw]
      by_cases h : fuel < first.threshold
      · rw [ite_eq_left h, ite_eq_left (show fuel < max first.threshold rest.threshold by omega)]
      · rw [ite_eq_right h]
        change Machine.runUnits fuel us (linkState w d first.next) = _
        rw [rest.run fuel w hw]
        simp only [show (fuel < max first.threshold rest.threshold) ↔ fuel < rest.threshold by omega]⟩

def prefixBudget? := prefixBudgetWith? unitBudget?

/-- Compare active prefixes at every budget where inert statements can be skipped. -/
def compare? (step : Step worlds) (s : State World.probe) (us vs : List LinkedUnit) :
    Option (PLift (∀ w, worlds w → ∀ d n, Machine.runUnits (n+2) us (linkState w d s) =
      Machine.runUnits (n+2) vs (linkState w d s))) := do
  let left ← prefixBudgetWith? step s us
  let right ← prefixBudgetWith? step s vs
  if matchBudget : left.threshold = right.threshold then
    let ⟨same⟩ ← StateMatch.probe left.next right.next
    return ⟨by
      intro w hw d n
      rw [left.run _ w hw, right.run _ w hw, matchBudget, same]⟩
  else none

def checkBudget? := compare? unitBudget?

end EsmSplit.Approaches.Operations.MachinePrefix

module

public import Operations.SourceReplayWorld
public import EsmSplit.CoreJS.CellFootprint
public import EsmSplit.CoreJS.LinkedPivotCheck
public import EsmSplit.CoreJS.StateMatch

public section

namespace EsmSplit.Approaches.Operations.SourceScalarExchange

open CoreJS CoreJS.LinkedBehavior ModuleFiles LiveClosureSource

variable {W : World} (call : Nat → Call W)

/-- These targets come from the fixed linked environments. A prefix can
change the store but cannot change either lexical address. -/
structure Scalar where
  id : Nat
  env : Env
  name : CoreJS.Name
  value : Float
  cell : Addr
  linked : env.vars.lookup name = some cell
  region : cell.region = id + 1

def Scalar.unit (a : Scalar) : LinkedUnit := (a.id, .decl .const a.name (.num a.value), a.env)

private def scalar? (u : LinkedUnit) : Option { a : Scalar // u = a.unit } := do
  match shape : u with
  | (id, .decl .const name (.num value), env) =>
    match linked : env.vars.lookup name with
    | some cell =>
      if region : cell.region = id + 1 then
        return ⟨⟨id, env, name, value, cell, linked, region⟩, shape⟩
      else none
    | none => none
  | _ => none

/-- Every successful lifted step exits its unit region, including a step
whose initializer called the recursive dispatcher. -/
theorem prefixRoot (n : Nat) (pre : List LinkedUnit) {s t : State W} (root : s.region = 0)
    (ok : units call n pre s = .ok () t) : t.region = 0 := by
  induction pre generalizing s with
  | nil =>
    change Res.ok () s = Res.ok () t at ok
    cases ok
    exact root
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [units, M.bind_apply] at ok
    cases h : inRegion id (step call n env stmt) s with
    | ok flow next =>
      obtain ⟨_, _, rfl⟩ := inRegion_ok_state h
      rw [h] at ok
      exact ih rfl ok
    | _ => rw [h] at ok; contradiction

/-- Lexical initialization uses setCell, not a mutable assignment. It
does not inspect the prior value, mutability or presence of the cell.
State.assign describes the exact array modification in all cases. -/
private theorem initScalar (a : Scalar) (n : Nat) (s : State W) (root : s.region = 0) :
    inRegion a.id (step call (n+2) a.env (.decl .const a.name (.num a.value))) s =
      .ok .normal (s.assign a.cell (.num a.value)) := by
  simp only [CoreJS.inRegion, step, rhs, callSite, evalExpr, pure_bind, initVar, a.linked]
  change Res.ok Flow.normal { s.assign a.cell (.num a.value) with region := 0 } = _
  rw [← root]
  rfl

/-- At the pair boundary the only dynamic premise is the root region.
Distinct owning regions force distinct writes even after arbitrary effects. -/
theorem commute (a b : Scalar) (different : a.id ≠ b.id) (tail : List LinkedUnit)
    (n : Nat) (s : State W) (root : s.region = 0) :
    units call n (a.unit :: b.unit :: tail) s = units call n (b.unit :: a.unit :: tail) s := by
  have disjoint : a.cell ≠ b.cell := by
    intro h
    exact different (Nat.succ.inj (a.region.symm.trans ((congrArg Addr.region h).trans b.region)))
  match n with
  | 0 | 1 => rfl
  | n + 2 =>
    simp only [Scalar.unit, units, M.bind_apply]
    rw [initScalar call a n s root, initScalar call b n s root]
    change units call (n+2) (b.unit :: tail) (s.assign a.cell (.num a.value)) =
      units call (n+2) (a.unit :: tail) (s.assign b.cell (.num b.value))
    simp only [Scalar.unit, units, M.bind_apply]
    rw [initScalar call b n (s.assign a.cell (.num a.value)) root,
        initScalar call a n (s.assign b.cell (.num b.value)) root]
    exact congrArg (units call (n+2) tail) (s.assign_comm _ _ _ _ disjoint)

private theorem append (n : Nat) (xs ys : List LinkedUnit) :
    units call n (xs ++ ys) = (units call n xs >>= fun _ => units call n ys) := by
  induction xs with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.cons_append, units, ih, bind_assoc]

/-- A single adjacent transposition at the first ID difference. Both
schedules retain the same code and free cells around the pair. -/
structure Swap (before after : List LinkedUnit) where
  pre : List LinkedUnit
  a : Scalar
  b : Scalar
  tail : List LinkedUnit
  different : a.id ≠ b.id
  original : before = pre ++ a.unit :: b.unit :: tail
  swapped : SameUnits (pre ++ b.unit :: a.unit :: tail) after

private def swap? (before after : List LinkedUnit) : Except String (Swap before after) := do
  let some i := (before.zip after).findIdx? fun (u, v) => u.id != v.id |
    throw "expected a changed schedule"
  let pre := before.take i
  match rest : before.drop i with
  | u :: v :: tail =>
    let some ⟨a, ha⟩ := scalar? u | throw "expected first numeric constant in its own region"
    let some ⟨b, hb⟩ := scalar? v | throw "expected second numeric constant in its own region"
    if diff : a.id ≠ b.id then
      let some ⟨same⟩ := sameUnits? (pre ++ b.unit :: a.unit :: tail) after |
        throw "expected one adjacent exchange with unchanged captures"
      return ⟨pre, a, b, tail, diff, by rw [← ha, ← hb, ← rest, List.take_append_drop], same⟩
    else throw "expected different unit IDs"
  | _ => throw "missing adjacent pair"

/-- The common prefix may run arbitrary lifted calls. Abrupt results
propagate directly; only a successful prefix reaches the exchange. -/
theorem exchange {before after : List LinkedUnit} (swap : Swap before after)
    (n : Nat) (s : State W) (root : s.region = 0) :
    units call n before s = units call n after s := by
  obtain ⟨pre, a, b, tail, diff, original, swapped⟩ := swap
  rw [original, ← SourceReplayWorld.units_same call n swapped]
  simp only [append, M.bind_apply]
  cases ran : units call n pre s with
  | ok done next =>
    cases done
    exact commute call a b diff tail n next (prefixRoot call n pre root ran)
  | _ => rfl

/-- Re-link the actual installed readback and check the transposition there.
The evidence gate and placement checks are prerequisites. -/
def check (p : CallableReceiver.Plan) (tree : Readback) :
    Except String (SourceReplayWorld.Certified p tree) := do
  let joined ← SourceEvidence.check p tree
  match decoded : GraphRealization.decode p.input p.final tree >>=
      (LinkedInput.installTemplates · p.final.templates) with
  | .error why => throw why
  | .ok candidate =>
    let pair ← checkProbePair p.initial.installed candidate
    let some ⟨ready⟩ := StateMatch.probe pair.before.ready pair.after.ready |
      throw "different linked states"
    let a := unitsOf pair.before.linked
    let b := unitsOf pair.after.linked
    let swap ← swap? (a.filter fun u => !u.stmt.inert) (b.filter fun u => !u.stmt.inert)
    if root : pair.before.ready.region = 0 then
      if empty : a.isEmpty = b.isEmpty then
        if exports : exportsMatchFrom pair.before pair.after = true then
          return ⟨joined, candidate, decoded, joined.rows.1, pair.sameExports exports,
            fun _ _ => SourceReplayWorld.linked _ pair ready root empty _ _
              fun _ => exchange _ swap _ _ root⟩
        else throw "different export cells"
      else throw "different empty schedules"
    else throw "expected root region"

end EsmSplit.Approaches.Operations.SourceScalarExchange

end

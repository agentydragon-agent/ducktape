module

public import Operations.SourceReplayWorld
public import EsmSplit.CoreJS.ExactProjectedSwap
public import EsmSplit.CoreJS.LinkedPivotCheck
public import EsmSplit.CoreJS.StateMatch

public section

namespace EsmSplit.Approaches.Operations.SourceScalarExchange

open CoreJS CoreJS.LinkedBehavior ModuleFiles LiveClosureSource

variable {W : World} (call : Nat → Call W)

def numeric (u : LinkedUnit) : Bool :=
  match u.stmt with
  | .decl .const _ (.num _) => true
  | _ => false

private theorem stock (n : Nat) (xs : List LinkedUnit) (h : xs.all numeric = true) :
    units call n xs = runUnits n xs := by
  induction xs with
  | nil => rfl
  | cons u us ih =>
    simp only [List.all_cons, Bool.and_eq_true] at h
    obtain ⟨here, rest⟩ := h
    obtain ⟨id, stmt, env⟩ := u
    have ordinary : step call n env stmt = execStmt n env stmt := by
      simp only [numeric, LinkedUnit.stmt] at here
      split at here
      · cases n with
        | zero => rfl
        | succ n => cases n <;> rfl
      · contradiction
    simp only [units, runUnits, runUnit, ordinary, ih rest]

private theorem append (n : Nat) (xs ys : List LinkedUnit) :
    units call n (xs ++ ys) = (units call n xs >>= fun _ => units call n ys) := by
  induction xs with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.cons_append, units, ih, bind_assoc]

/-- A single adjacent transposition at the first ID difference. The exact
checker sees only the numeric segment, never the recursive continuation. -/
structure Swap (ready : State World.probe) (before after : List LinkedUnit) where
  pre : List LinkedUnit
  a : LinkedUnit
  b : LinkedUnit
  tail : List LinkedUnit
  different : a.id ≠ b.id
  original : before = pre ++ a :: b :: tail
  swapped : SameUnits (pre ++ b :: a :: tail) after
  literals : (pre ++ [a, b]).all numeric = true
  exactPair : ExactProjectedSwap.EqualRuns ready (pre ++ [a, b]) (pre ++ [b, a])

private def swap? (ready : State World.probe) (before after : List LinkedUnit) :
    Except String (Swap ready before after) := do
  let some i := (before.zip after).findIdx? fun (u, v) => u.id != v.id |
    throw "expected a changed schedule"
  let pre := before.take i
  match rest : before.drop i with
  | a :: b :: tail =>
    if diff : a.id ≠ b.id then
      if lit : (pre ++ [a, b]).all numeric = true then
        let some ⟨same⟩ := sameUnits? (pre ++ b :: a :: tail) after |
          throw "expected one adjacent exchange with unchanged captures"
        let ⟨runs⟩ ← (ExactProjectedSwap.checkSchedule ready (pre ++ [a, b]) (pre ++ [b, a])).mapError
          fun e => e.reason
        return ⟨pre, a, b, tail, diff, by rw [← rest, List.take_append_drop], same, lit, runs⟩
      else throw "expected numeric constants through the exchange"
    else throw "expected different unit IDs"
  | _ => throw "missing adjacent pair"

/-- Equality at the cut includes the entire machine (including allocation
regions) or the same abrupt result. Only then bind the common lifted suffix. -/
theorem exchange {ready : State World.probe} {before after : List LinkedUnit}
    (swap : Swap ready before after) (d : Display) (n : Nat) :
    units call n before (linkState W d ready) = units call n after (linkState W d ready) := by
  obtain ⟨pre, a, b, tail, _, original, swapped, lit, pair⟩ := swap
  have rev : (pre ++ [b, a]).all numeric = true := by
    simpa only [List.all_append, List.all_cons, List.all_nil, Bool.and_eq_true, and_assoc,
      and_left_comm, and_comm] using lit
  rw [original, ← SourceReplayWorld.units_same call n swapped]
  have cut : units call n (pre ++ [a, b]) (linkState W d ready) =
      units call n (pre ++ [b, a]) (linkState W d ready) := by
    rw [stock call n _ lit, stock call n _ rev, pair W d n]
  rw [show pre ++ a :: b :: tail = (pre ++ [a, b]) ++ tail by simp,
      show pre ++ b :: a :: tail = (pre ++ [b, a]) ++ tail by simp]
  rw [append call n _ tail, append call n _ tail, M.bind_apply, M.bind_apply, cut]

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
    let swap ← swap? pair.before.ready (a.filter fun u => !u.stmt.inert) (b.filter fun u => !u.stmt.inert)
    if root : pair.before.ready.region = 0 then
      if empty : a.isEmpty = b.isEmpty then
        if exports : exportsMatchFrom pair.before pair.after = true then
          return ⟨joined, candidate, decoded, joined.rows.1, pair.sameExports exports,
            fun _ _ => SourceReplayWorld.linked _ pair ready root empty _ _
              fun _ => exchange _ swap _ _⟩
        else throw "different export cells"
      else throw "different empty schedules"
    else throw "expected root region"

end EsmSplit.Approaches.Operations.SourceScalarExchange

end

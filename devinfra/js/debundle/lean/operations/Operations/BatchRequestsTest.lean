module

public import Operations.SelectorReadback
import all Operations.Resolved
import all Operations.SelectorReadback

namespace EsmSplit.Approaches.Operations.BatchRequestsTest

open Resolved

private abbrev Rows := List (String × List String)

-- Filtering on keys preserves exactly the lookup of keys that survive.
private theorem lookupFilter (p : String → Bool) (rows : Rows) (k : String) :
    (rows.filter (fun row => p row.1)).lookup k = if p k then rows.lookup k else none := by
  induction rows with
  | nil => simp
  | cons row rest ih =>
    rcases row with ⟨m, v⟩
    by_cases h : m = k
    · subst m
      cases hp : p k <;> simp [hp, ih]
    · cases hp : p m <;> simp [hp, List.lookup_cons, beq_eq_false_iff_ne.mpr (Ne.symm h), ih]

private theorem rowFold (rows acc : Rows) (k : String) :
    (rows.foldl (fun a r => a.filter (·.1 != r.1) ++ [r]) acc).lookup k =
      (rows.reverse.lookup k).or (acc.lookup k) := by
  induction rows generalizing acc with
  | nil => rfl
  | cons r rest ih =>
    rcases r with ⟨m, v⟩
    rw [List.foldl_cons, ih, List.reverse_cons]
    simp only [List.lookup_append, List.lookup_cons, List.lookup_nil]
    rw [lookupFilter (fun x => x != m) acc k]
    by_cases h : m = k
    · subst m; simp
    · simp [beq_eq_false_iff_ne.mpr (Ne.symm h), Ne.symm h]

private theorem stepFold (steps : List Step) (acc : Rows) (k : String) :
    (steps.foldl (fun a s => s.imports.foldl (fun a r => a.filter (·.1 != r.1) ++ [r]) a) acc).lookup k =
      ((steps.flatMap (·.imports)).reverse.lookup k).or (acc.lookup k) := by
  induction steps generalizing acc with
  | nil => rfl
  | cons s ss ih =>
    simp only [List.foldl_cons, ih, rowFold, List.flatMap_cons, List.reverse_append,
      List.lookup_append, Option.or_assoc]

/-- The last row in step order, including the last of multiple rows in one step. -/
public abbrev lastRow (steps : List Step) (k : String) :=
  (steps.flatMap (·.imports)).reverse.lookup k

/-- Per-move fallback matters: a missing declaration preserves even an exact
order, whereas an explicit empty list replaces it with a declared order. -/
public abbrev requested (steps : List Step) (m : Move) : MoveOperation :=
  match lastRow steps m.operation.target with
  | some v => { m.operation with importOrder := .declared v }
  | none => m.operation

/-- One ordered move per original move, and exactly the last declaration for
each non-target module. No uniqueness assumption on input keys is needed. -/
public theorem batchRequests (steps : List Step) :
    ∃ moves imports, Step.batch steps = .batch moves imports .checked ∧
      moves = steps.flatMap (fun s => s.moves.map (requested steps)) ∧
      ∀ k, imports.lookup k = if (moves.map (·.target)).contains k then none else lastRow steps k := by
  unfold Step.batch
  refine ⟨_, _, rfl, ?_, ?_⟩
  · simp only [stepFold, List.lookup_nil, Option.or_none]
    rfl
  · intro k
    have filtered (ms : List String) (rs : Rows) :
        (rs.filter (fun (m, _) => !ms.contains m)).lookup k =
          if ms.contains k then none else rs.lookup k := by
      have e : (fun (r : String × List String) => match r with | (m, _) => !ms.contains m) =
          (fun r => !ms.contains r.1) := by funext r; cases r; rfl
      rw [e, lookupFilter (fun m => !ms.contains m)]
      cases ms.contains k <;> rfl
    rw [filtered]
    simp only [stepFold, List.lookup_nil, Option.or_none, lastRow]

/-- State the same facts on the operation list used by selector realization.
An empty selection emits no operation; the theorem requires a nonempty batch. -/
public theorem selectedRequests (steps : List Step) (ne : steps ≠ []) :
    ∃ moves imports, SelectorReadback.operations false steps = [.batch moves imports .checked] ∧
      moves = steps.flatMap (fun s => s.moves.map (requested steps)) ∧
      ∀ k, imports.lookup k = if (moves.map (·.target)).contains k then none else lastRow steps k := by
  obtain ⟨ms, rs, eq, hm, hr⟩ := batchRequests steps
  exact ⟨ms, rs, by cases steps <;> simp_all [SelectorReadback.operations], hm, hr⟩

end EsmSplit.Approaches.Operations.BatchRequestsTest

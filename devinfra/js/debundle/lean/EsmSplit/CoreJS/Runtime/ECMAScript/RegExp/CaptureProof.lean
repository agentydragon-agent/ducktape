module

public import EsmSplit.CoreJS.Runtime.ECMAScript.RegExp.SubstitutionProof
public import EsmSplit.CoreJS.Runtime.ECMAScript.RegExp.Capture

public section

namespace CoreJS.RegExpCapture

theorem attempt_consumes {b input hit} (found : attempt b input = some hit) :
    hit.matched ≠ [] ∧ input = hit.matched ++ hit.rest ∧ hit.slot = b.slot := by
  unfold attempt at found
  split at found
  · next ok =>
    simp only [Bool.and_eq_true, Bool.not_eq_true'] at ok
    obtain ⟨rest, eq⟩ := List.isPrefixOf_iff_prefix.mp ok.2
    cases found
    subst input
    have nonempty : b.fixed ≠ [] := by
      intro empty
      simp [empty] at ok
    simp [nonempty]
  · contradiction

/-- No earlier alternative could match the same original suffix. -/
theorem first_ordered {choices input hit} (found : first choices input = some hit) :
    ∃ earlier b later, choices = earlier ++ b :: later ∧
      (∀ skipped ∈ earlier, attempt skipped input = none) ∧ attempt b input = some hit := by
  induction choices with
  | nil => simp [first] at found
  | cons b bs ih =>
    cases h : attempt b input with
    | some result =>
      simp [first, List.findSome?, h] at found
      subst result
      exact ⟨[], b, bs, rfl, by simp, h⟩
    | none =>
      have next : first bs input = some hit := by
        simpa [first, List.findSome?, h] using found
      obtain ⟨earlier, selected, later, rfl, failed, success⟩ := ih next
      refine ⟨b :: earlier, selected, later, rfl, ?_, success⟩
      intro skipped member
      rcases List.mem_cons.mp member with rfl | inTail
      · exact h
      · exact failed _ inTail

private theorem first_missed {choices input} (miss : first choices input = none) :
    ∀ b ∈ choices, attempt b input = none := by
  induction choices with
  | nil => simp
  | cons b bs ih =>
    cases h : attempt b input with
    | some result => simp [first, List.findSome?, h] at miss
    | none =>
      have next : first bs input = none := by
        simpa [first, List.findSome?, h] using miss
      intro skipped member
      rcases List.mem_cons.mp member with rfl | inTail
      · exact h
      · exact ih next _ inTail

/-- A global replacement copies a unit only if all alternatives failed.
Each hit consumes a nonempty prefix and expands the original template
using just the winning alternative's capture, including an absent slot. -/
inductive Replaced (choices : List Branch) (template : Units) : Units → Units → Prop where
  | nil : Replaced choices template [] []
  | miss {c tail out} (failed : ∀ b ∈ choices, attempt b (c :: tail) = none)
      (rest : Replaced choices template tail out) : Replaced choices template (c :: tail) (c :: out)
  | hit {input earlier b later piece out} {selected : Hit}
      (order : choices = earlier ++ b :: later)
      (failed : ∀ skipped ∈ earlier, attempt skipped input = none)
      (found : attempt b input = some selected)
      (progress : selected.matched ≠ []) (split : input = selected.matched ++ selected.rest)
      (sub : RegExpSubstitution.Expansion true selected.matched b.slot template piece)
      (rest : Replaced choices template selected.rest out) :
      Replaced choices template input (piece ++ out)

private theorem scan_correct {choices template parts n input output}
    (parsed : RegExpSubstitution.parse true template = some parts)
    (ok : scan choices parts n input = some output) : Replaced choices template input output := by
  induction n generalizing input output with
  | zero =>
    cases input <;> simp [scan] at ok
    subst output
    exact .nil
  | succ n ih =>
    cases input with
    | nil =>
      simp [scan] at ok
      subst output
      exact .nil
    | cons c tail =>
      cases h : first choices (c :: tail) with
      | none =>
        cases next : scan choices parts n tail with
        | none => simp [scan, h, next] at ok
        | some out =>
          simp [scan, h, next] at ok
          subst output
          exact .miss (first_missed h) (ih next)
      | some selected =>
        cases next : scan choices parts n selected.rest with
        | none => simp [scan, h, next] at ok
        | some out =>
          simp [scan, h, next] at ok
          subst output
          obtain ⟨earlier, b, later, order, failed, found⟩ := first_ordered h
          obtain ⟨progress, split, slot⟩ := attempt_consumes found
          rw [slot]
          exact .hit order failed found progress split
            (RegExpSubstitution.expand_correct parsed _ _) (ih next)

/-- Recover ordered non-overlapping matches from the actual evaluator result. -/
theorem replace_correct {obj proto : Obj} {rx : RegExpData} {choices}
    {text replacement result : JSString} {write : Bool}
    (slots : obj.regexp = some rx) (global : rx.flags = "g") (multi : literalMatchUnits rx.pattern = none)
    (matcher : compile rx.pattern = some choices)
    (ok : guardedWordReplacement obj proto text replacement = some (write, result)) :
    write = true ∧
    Replaced choices replacement.units text.units result.units := by
  obtain ⟨written, _, replaced⟩ := RegExpSubstitution.guarded_global slots global ok
  refine ⟨written, ?_⟩
  rw [RegExpData.replaceString_capture global multi matcher] at replaced
  cases parsed : RegExpSubstitution.parse true replacement.units with
  | none => simp [replace, guard, parsed] at replaced
  | some parts =>
    cases scanned : scan choices parts text.units.length text.units with
    | none => simp [replace, guard, parsed, scanned] at replaced
    | some output =>
      by_cases within : text.units.length ≤ 1024 ∧ replacement.units.length ≤ 256
      · simp [replace, guard, within, parsed, scanned] at replaced
        subst result
        rw [JSString.units_ofUnits]
        exact scan_correct parsed scanned
      · simp [replace, guard, within, parsed, scanned] at replaced
        cases replaced

/-- Any refusal, including a malformed template on a miss, leaves
dispatch with the world before the intrinsic can write lastIndex. -/
theorem declined_ineligible {W : World} {s : State W} {a : Addr} {obj : Obj}
    {rx : RegExpData} {choices} {text replacement : JSString}
    (atObj : s.objAt a = some obj) (slots : obj.regexp = some rx) (global : rx.flags = "g")
    (multi : literalMatchUnits rx.pattern = none) (matcher : compile rx.pattern = some choices)
    (declined : replace choices text replacement = none) (args : List Val) :
    regexpWordReplaceEligible s "String.prototype.replace" (.str text)
      (.obj a :: .str replacement :: args) = false := by
  rw [← RegExpData.replaceString_capture global multi matcher] at declined
  exact RegExpSubstitution.declined_ineligible atObj slots declined args

end CoreJS.RegExpCapture

end

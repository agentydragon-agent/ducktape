module

public import EsmSplit.CoreJS.Runtime.ECMAScript.RegExp.Operations
public import EsmSplit.CoreJS.Runtime.ECMAScript.RegExp.Pattern

public section

namespace CoreJS.RegExpSubstitution

/-- [GetSubstitution](https://tc39.es/ecma262/#sec-getsubstitution) on a
one-unit match. Each rule consumes original template text, never output. -/
inductive Expansion (matched : UInt16) : List UInt16 → List UInt16 → Prop where
  | nil : Expansion matched [] []
  | text {c raw out} (plain : c ≠ 36) (rest : Expansion matched raw out) :
      Expansion matched (c :: raw) (c :: out)
  | dollar {raw out} (rest : Expansion matched raw out) :
      Expansion matched (36 :: 36 :: raw) (36 :: out)
  | whole {raw out} (rest : Expansion matched raw out) :
      Expansion matched (36 :: 38 :: raw) (matched :: out)

theorem expand_correct {raw parts} (parsed : parse raw = some parts) (matched : UInt16) :
    Expansion matched raw (expand parts matched) := by
  cases raw with
  | nil =>
    simp [parse] at parsed
    subst parts
    exact .nil
  | cons c rest =>
    by_cases dollar : c = 36
    · subst c
      cases rest with
      | nil => simp [parse] at parsed
      | cons t tail =>
        by_cases escaped : t = 36
        · subst t
          simp only [parse, BEq.rfl, ↓reduceIte] at parsed
          obtain ⟨_, h, rfl⟩ := Option.map_eq_some_iff.mp parsed
          exact .dollar (expand_correct h matched)
        · by_cases whole : t = 38
          · subst t
            simp [parse, Option.map_eq_some_iff] at parsed
            obtain ⟨_, h, rfl⟩ := parsed
            exact .whole (expand_correct h matched)
          · simp [parse, escaped, whole] at parsed
    · unfold parse at parsed
      simp [dollar, Option.map_eq_some_iff] at parsed
      obtain ⟨_, h, rfl⟩ := parsed
      exact .text dollar (expand_correct h matched)
termination_by structural raw

/-- A global scan consumes one original input unit per step. Hits use the
same unmodified template, misses copy their unit in place. -/
inductive Replaced (units template : List UInt16) : List UInt16 → List UInt16 → Prop where
  | nil : Replaced units template [] []
  | miss {c text out} (skip : c ∉ units) (rest : Replaced units template text out) :
      Replaced units template (c :: text) (c :: out)
  | hit {c text piece out} (found : c ∈ units) (sub : Expansion c template piece)
      (rest : Replaced units template text out) :
      Replaced units template (c :: text) (piece ++ out)

/-- From the actual RegExp replacement result, recover an ordered derivation
over the original UTF-16 units, including adjacent hits and lone surrogates. -/
theorem replace_correct {rx : RegExpData} {text replacement result : JSString} {units : List UInt16}
    (global : rx.flags = "g") (matcher : literalMatchUnits rx.pattern = some units)
    (ok : rx.replaceString text replacement = some result) :
    Replaced units replacement.units text.units result.units := by
  rw [RegExpData.replaceString_units global matcher] at ok
  cases parsed : parse replacement.units with
  | none => simp [replace, parsed] at ok
  | some parts =>
    simp [replace, parsed] at ok
    subst result
    rw [JSString.units_ofUnits]
    induction text.units with
    | nil => exact .nil
    | cons c rest ih =>
      by_cases member : c ∈ units
      · simp only [List.flatMap_cons, member, ↓reduceIte]
        exact .hit member (expand_correct parsed c) ih
      · simp only [List.flatMap_cons, member, ↓reduceIte, List.cons_append, List.nil_append]
        exact .miss member ih

/-- A successful guarded global replacement requires the ordinary writable
lastIndex slot at positive zero and selects the evaluator's checked write.
The final zero then has the same representation as the initial value. -/
theorem guarded_correct {obj proto : Obj} {rx : RegExpData} {units : List UInt16}
    {text replacement result : JSString} {write : Bool}
    (slots : obj.regexp = some rx) (global : rx.flags = "g")
    (matcher : literalMatchUnits rx.pattern = some units)
    (ok : guardedWordReplacement obj proto text replacement = some (write, result)) :
    write = true ∧
    (∃ index : Float, obj.props = [(.str "lastIndex", .data (.num index) true false false)] ∧
      index.toBits = 0) ∧
    Replaced units replacement.units text.units result.units := by
  simp only [guardedWordReplacement, slots] at ok
  split at ok
  · next index props =>
    by_cases intact : (index.toBits == 0 && obj.proto == some regexpProto &&
        proto.props == regexpPrototype.props) = true
    · have zero : index.toBits = 0 := by
        simp only [Bool.and_eq_true, beq_iff_eq] at intact
        exact intact.1.1
      cases replaced : rx.replaceString text replacement with
      | none => simp [guard, intact, replaced] at ok
      | some output =>
        simp [guard, intact, replaced, global] at ok
        obtain ⟨rfl, rfl⟩ := ok
        exact ⟨rfl, ⟨index, props, zero⟩, replace_correct global matcher replaced⟩
    · simp [guard, intact] at ok
      cases ok
  · contradiction

/-- Even if the input has no hits, an unsupported template cannot select
the internal replacement path. Dispatch remains with the existing world
before any write to lastIndex. -/
theorem unsupported_ineligible {W : World} {s : State W} {a : Addr} {obj : Obj}
    {rx : RegExpData} {units : List UInt16} {replacement : JSString}
    (atObj : s.objAt a = some obj) (slots : obj.regexp = some rx) (global : rx.flags = "g")
    (matcher : literalMatchUnits rx.pattern = some units) (declined : parse replacement.units = none)
    (text : JSString) (args : List Val) :
    regexpWordReplaceEligible s "String.prototype.replace" (.str text)
      (.obj a :: .str replacement :: args) = false := by
  have no : rx.replaceString text replacement = none := by
    rw [RegExpData.replaceString_units global matcher]
    simp [replace, declined]
  have refused (proto : Obj) : guardedWordReplacement obj proto text replacement = none := by
    simp only [guardedWordReplacement, slots]
    split
    · simp [guard, no]
    · rfl
  cases root : s.objAt regexpProto <;> simp [regexpWordReplaceEligible, atObj, root, refused]

end CoreJS.RegExpSubstitution

end

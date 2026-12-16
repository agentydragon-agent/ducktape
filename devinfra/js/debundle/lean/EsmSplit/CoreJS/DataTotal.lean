module

public import EsmSplit.CoreJS.FunctionTotal

@[expose] public section

/-!
# Defining fresh data properties

The modeled [CreateDataPropertyOrThrow](https://tc39.es/ecma262/#sec-createdatapropertyorthrow)
case adds a missing string key to an extensible object outside region zero.
It excludes arrays, integer-indexed views and proxies. Other keys retain
their values, so the remaining distinct names are still fresh.
-/

namespace CoreJS

variable {W : World}

private theorem lookup_map_replace {k k' : PropertyKey} {p : Property} (h : k' ≠ k) :
    ∀ props : List (PropertyKey × Property),
      (props.map fun (q : PropertyKey × Property) =>
          if q.1 == k then (q.1, p) else (q.1, q.2)).lookup k' = props.lookup k'
  | [] => rfl
  | (k0, p0) :: qs => by
    have rest := lookup_map_replace (p := p) h qs
    by_cases h0 : k0 = k
    · subst h0
      have hk' : (k' == k0) = false := by simpa using h
      simp only [List.map_cons, beq_self_eq_true, ↓reduceIte, List.lookup, hk']
      exact rest
    · have hb : (k0 == k) = false := by simpa using h0
      simp only [List.map_cons, hb, Bool.false_eq_true, ↓reduceIte, List.lookup]
      split
      · rfl
      · exact rest

private theorem lookup_append_ne {k k' : PropertyKey} {p : Property} (h : k' ≠ k) :
    ∀ props : List (PropertyKey × Property), (props ++ [(k, p)]).lookup k' = props.lookup k'
  | [] => by simp [List.lookup, show (k' == k) = false by simpa using h]
  | (k0, p0) :: qs => by
    simp only [List.cons_append, List.lookup]
    split
    · rfl
    · exact lookup_append_ne (p := p) h qs

theorem lookup_setOwn_ne {props : List (PropertyKey × Property)} {k k' : PropertyKey}
    {p : Property} (h : k' ≠ k) : (setOwn props k p).lookup k' = props.lookup k' := by
  unfold setOwn
  split
  · exact lookup_map_replace h props
  · exact lookup_append_ne h props

/-- Defining a property whose definition succeeds on an existing ordinary
object completes, and changes only that object. -/
theorem defineOwn_total {a : Addr} {k : PropertyKey} {d : Desc} {s : State W} {o : Obj}
    (ho : s.objAt a = some o) (frozen : o.extensible = true) (array : o.array = false) (noView : o.integerView = none) (ordinary : o.proxy = none)
    (hr : a.region ≠ 0) (hs : Sized s) {p : Property} (hp : applyDesc (o.props.lookup k) d = .ok (some p)) :
    ∃ t, defineOwn a k d s = .ok () t ∧ Sized t ∧ t.cells = s.cells ∧
      (∀ b, b ≠ a → t.objAt b = s.objAt b) ∧ t.objAt a = some (o.withWrite fun o => { o with props := setOwn o.props k p }) := by
  have index : ownIndexWrite o k = some none := by simp [ownIndexWrite, array, noView]
  have getNonProxyObj_eq : (getNonProxyObj a : M W Obj) s = .ok o s := by simp [getNonProxyObj, ho, ordinary]
  obtain ⟨_, t, hm, ht, _⟩ := total_modifyObj (W := W) a
    (Obj.withWrite fun o' => { o' with props := defineOwnProps none o' k p }) s hs
  have run : (defineOwn a k d : M W Unit) s =
      modifyObj a (Obj.withWrite fun o' => { o' with props := defineOwnProps none o' k p }) s := by
    simp [defineOwn, defineOwnWith, M.bind_apply, getNonProxyObj_eq, frozen, array, index, hp, lift, pure, writeObj_of_region hr] <;> rfl
  refine ⟨t, run.trans hm, ht, by cases hm; rfl, fun b hb => by cases hm; exact objAt_modify s a _ b hb, ?_⟩
  rw [modifyObj_self ho hm]
  rfl

/-- An ordinary extensible object without properties named `names`. -/
def Fresh (s : State W) (a : Addr) (names : List String) : Prop :=
  ∃ o, s.objAt a = some o ∧ o.extensible = true ∧ o.array = false ∧ o.integerView = none ∧ o.proxy = none ∧ a.region ≠ 0 ∧
    ∀ x ∈ names, o.props.lookup (.str x) = none

theorem Fresh.of_eq {s t : State W} {a : Addr} {names : List String} (h : Fresh s a names)
    (same : t.objAt a = s.objAt a) : Fresh t a names :=
  let ⟨o, ho, rest⟩ := h
  ⟨o, same.trans ho, rest⟩

/-- The descriptor `CreateDataProperty` passes. -/
abbrev dataDesc (v : Val) : Desc :=
  { value := some v, writable := some true, enumerable := some true, configurable := some true }

/-- Data definitions of fresh names complete, and the remaining names stay fresh. -/
theorem createData_fresh {a : Addr} {name : String} {names : List String} {v : Val} {s : State W}
    (h : Fresh s a (name :: names)) (distinct : name ∉ names) (hs : Sized s) :
    ∃ t, createData a (.str name) v s = .ok () t ∧ Sized t ∧ t.cells = s.cells ∧
      (∀ b, b ≠ a → t.objAt b = s.objAt b) ∧ Fresh t a names := by
  obtain ⟨o, ho, frozen, array, noView, ordinary, region, fresh⟩ := h
  have absent := fresh name List.mem_cons_self
  obtain ⟨t, run, ht, cells, others, hobj⟩ :=
    defineOwn_total (d := dataDesc v) (p := .data v true true true) ho frozen array noView ordinary region hs
      (by rw [absent]; rfl)
  refine ⟨t, run, ht, cells, others, _, hobj, by simpa using frozen, by simpa using array, by simpa using noView, by simpa using ordinary, region, fun x hx => ?_⟩
  have ne : PropertyKey.str x ≠ .str name := by
    intro eq; cases eq; exact distinct hx
  simp only [Obj.withWrite_props, lookup_setOwn_ne ne]
  exact fresh x (List.mem_cons_of_mem _ hx)

end CoreJS

end

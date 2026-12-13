module

public import EsmSplit.CoreJS.Runtime.Object.Access

public section

namespace CoreJS

variable {W : World}

/-- The evidence recovered from a successful presence test names both
live prototype objects. A false result rules out a descriptor (even a
getter returning undefined) on either link. -/
theorem weakMapTag?_evidence {s : State W} {name : String} {present : Bool}
    (found : weakMapTag? s name = some present) :
    name = CollectionKind.weakMap.identity ∧
    ∃ host fn root, W.hostObject name = some host ∧ host.identity = name ∧
      host.htmlDda = false ∧ host.inheritsFunctionTag = true ∧
      s.objAt functionProto = some fn ∧ fn.proxy = none ∧ fn.proto = some objectProto ∧
      s.objAt objectProto = some root ∧ root.proxy = none ∧ root.proto = none ∧
      (present = false ↔ fn.props.lookup (.wellKnownSymbol .toStringTag) = none ∧
        root.props.lookup (.wellKnownSymbol .toStringTag) = none) := by
  have passed {p : Prop} [Decidable p] {u : Unit} (ok : (guard p : Option Unit) = some u) : p := by
    by_cases no : p
    · exact no
    simp [guard, no, show (failure : Option Unit) = none from rfl] at ok
  unfold weakMapTag? at found
  obtain ⟨_, hname, found⟩ := Option.bind_eq_some_iff.mp found
  obtain ⟨host, hhost, found⟩ := Option.bind_eq_some_iff.mp found
  obtain ⟨_, hid, found⟩ := Option.bind_eq_some_iff.mp found
  obtain ⟨fn, hfn, found⟩ := Option.bind_eq_some_iff.mp found
  obtain ⟨root, hroot, found⟩ := Option.bind_eq_some_iff.mp found
  obtain ⟨_, hchain, result⟩ := Option.bind_eq_some_iff.mp found
  have identity := passed hid
  have chain := passed hchain
  simp only [Bool.and_eq_true, beq_iff_eq, Bool.not_eq_true', Option.isNone_iff_eq_none] at identity chain
  refine ⟨beq_iff_eq.mp (passed hname), host, fn, root, hhost, identity.1.1, identity.1.2, identity.2,
    hfn, chain.1.1.1, chain.1.1.2, hroot, chain.1.2, chain.2, ?_⟩
  rw [← Option.some.inj result]
  simp

/-- The actual in-operator only accepts this well-known key on the
observed constructor. Its result agrees with the live descriptor test
and the entire evaluator state is unchanged. -/
theorem hasProp_host_symbol {s t : State W} {name : String} {key : WellKnownSymbol} {v : Val}
    (ok : hasProp (.wellKnownSymbol key) (.host name) s = .ok v t) :
    key = .toStringTag ∧ name = CollectionKind.weakMap.identity ∧ t = s ∧
    ∃ found, weakMapTag? s name = some found ∧ v = .bool found := by
  change hasHostSymbol name (.wellKnownSymbol key) s = .ok v t at ok
  by_cases same : key = .toStringTag
  · subst key
    cases result : weakMapTag? s name with
    | none => simp [hasHostSymbol, result] at ok
    | some present =>
      simp [hasHostSymbol, result] at ok
      exact ⟨rfl, (weakMapTag?_evidence result).1, ok.2.symm, present, rfl, ok.1.symm⟩
  · simp [hasHostSymbol, same] at ok

end CoreJS

end

module

public import EsmSplit.CoreJS.Runtime.Object.Access
public import EsmSplit.CoreJS.StableIntrinsicDescriptor

@[expose] public section

namespace CoreJS.StableIntrinsic

theorem member_ok {d : StableIntrinsic} {w : World} (hw : d.Satisfied w)
    (route : d.dispatched = true) (plain : modeledRealmAddr? d.property.value.val = none) :
    (hostMember d.binding.identity.handle d.property.key : M w Val) = pure d.property.value.val := by
  simp only [dispatched, Bool.or_eq_true] at route
  rcases route with observed | isConstant
  · have notConstant : d.constant = false := by simp [constant, observed]
    simp only [hostMember, observed, ↓reduceIte,
      (hw.2 notConstant).readObservedRef_eq_pure plain]
  · have parts := isConstant
    simp only [constant, Bool.and_eq_true, Bool.not_eq_true', bne_iff_ne, ne_eq,
      beq_iff_eq] at parts
    obtain ⟨⟨notObserved, notSymbol⟩, found⟩ := parts
    simp only [hostMember, notObserved, beq_iff_eq, notSymbol, found,
      Bool.false_eq_true, ↓reduceIte]

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) for a resolved ambient
binding followed by a string-keyed property reference. Only direct host
identities are covered: neither read converts a handle to a realm object,
and the member is observed or constant. No accessor can run. Retain the
receiver for [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall);
the continuation may still have effects or complete abruptly. -/
theorem getValue_bind {d : StableIntrinsic} {w : World} {α : Type} (hw : d.Satisfied w)
    (direct : d.DirectRead) (call : Call w) (k : Val → Val → M w α) :
    (readObservedRef (.binding d.binding.name) >>= fun base =>
      getProp call base (.str d.property.key) >>= k base) =
      k (.host d.binding.identity.handle) d.property.value.val := by
  obtain ⟨route, owner, value⟩ := direct
  rw [hw.1.readObservedRef_eq_pure owner, pure_bind]
  change (hostMember d.binding.identity.handle d.property.key >>= k (.host d.binding.identity.handle)) = _
  rw [member_ok hw route value, pure_bind]

end CoreJS.StableIntrinsic

end

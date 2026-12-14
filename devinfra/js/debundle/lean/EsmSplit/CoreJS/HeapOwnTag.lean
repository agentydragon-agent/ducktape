module

public import EsmSplit.CoreJS.Eval

public section

namespace CoreJS

/-- The guard admits exactly the two resolved intrinsics, one represented
object and the well-known key. A replacement or a namesake symbol fails. -/
theorem heapOwnTagCall_iff (name : String) (this : Val) (args : List Val) :
    (name == IntrinsicName.functionCall && heapOwnTagCall this args) = true ↔
      name = IntrinsicName.functionCall ∧ this = .host IntrinsicName.objectHasOwnProperty ∧
      ∃ a, args = [.obj a, .symbol (.wellKnown .toStringTag)] := by
  rw [Bool.and_eq_true, beq_iff_eq]
  constructor
  · rintro ⟨fn, hit⟩
    unfold heapOwnTagCall at hit
    split at hit
    · exact ⟨fn, rfl, _, rfl⟩
    · contradiction
  · rintro ⟨fn, rfl, a, rfl⟩
    exact ⟨fn, rfl⟩

/-- The ordinary dispatcher performs the live own-descriptor operation
before any handoff. This preserves its state, exceptions and refusals,
including refusal of an active proxy trap, in every world. -/
theorem callFn_heapOwnTag {W : World} (s : State W) (n : Nat) (a : Addr) :
    callFn (n + 1) (.host IntrinsicName.functionCall) (.host IntrinsicName.objectHasOwnProperty)
      [.obj a, .symbol (.wellKnown .toStringTag)] s =
      (do
        let found ← getOwnProperty a (.symbol (.wellKnown .toStringTag))
        pure (Val.bool found.isSome)) s := by
  let receiver := Val.host IntrinsicName.objectHasOwnProperty
  let args := [Val.obj a, .symbol (.wellKnown .toStringTag)]
  have answer : hostAnswers s IntrinsicName.functionCall receiver args = true := by
    simp [hostAnswers, receiver, args, heapOwnTagCall]
  change hostInvoke (fun run => run) (converse n) IntrinsicName.functionCall receiver args s = _
  have localCall : CollectionCall.local? IntrinsicName.functionCall receiver args = none := rfl
  simp only [hostInvoke, localCall, M.bind_apply, getState, answer,
    show IntrinsicName.resumesGenerator IntrinsicName.functionCall = false from rfl, Bool.and_false,
    show (IntrinsicName.functionCall == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (IntrinsicName.functionCall == Object.hasOwnHandle) = false from rfl, Bool.false_eq_true, ↓reduceIte]
  rfl

end CoreJS

end

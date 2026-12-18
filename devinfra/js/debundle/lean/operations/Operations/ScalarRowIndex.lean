module

public import Operations.AlignedScalarRows

@[expose] public section

namespace EsmSplit.Approaches.Operations.AlignedScalarRows

open CoreJS CoreJS.LinkedBehavior

/-- Build once in source order of precedence: the first occurrence wins,
including on inputs that the permutation checker will eventually reject. -/
def rowIndex (rows : List LinkedUnit) : Std.HashMap Nat LinkedUnit :=
  rows.foldr (fun u t => t.insert u.id u) {}

theorem rowIndex_find (rows : List LinkedUnit) (id : Nat) :
    (rowIndex rows)[id]? = rows.find? (fun u => u.id == id) := by
  induction rows with
  | nil => simp [rowIndex]
  | cons u us ih =>
    simp only [rowIndex, List.foldr_cons] at ih ⊢
    rw [Std.HashMap.getElem?_insert]
    by_cases h : u.id = id
    · simp [h]
    · simp [h, Ne.symm h, ih]

def indexedRow (t : Std.HashMap Nat LinkedUnit) (id : Nat) : LinkedUnit :=
  t[id]?.getD (id, .expr .undef, ⟨[], .undef, none⟩)

theorem indexedRow_eq (rows : List LinkedUnit) : indexedRow (rowIndex rows) = rowAt rows := by
  funext id
  simp [indexedRow, rowAt, rowIndex_find]

/-- Reuse one index for both sides. Transport the returned proofs back to
the original row function, so consumers keep the same alignment obligations. -/
def indexedSides (source target : List LinkedUnit) :
    Except String (PLift (Side source (rowAt source) ∧ Side target (rowAt source))) := do
  let row := indexedRow (rowIndex source)
  let some ⟨left⟩ := side? source row | throw "source row mismatch"
  let some ⟨right⟩ := side? target row | throw "candidate row mismatch"
  return ⟨by simpa only [row, indexedRow_eq] using And.intro left right⟩

end EsmSplit.Approaches.Operations.AlignedScalarRows
end

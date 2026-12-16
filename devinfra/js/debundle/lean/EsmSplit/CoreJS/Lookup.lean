module

public section

namespace CoreJS

variable {α γ : Type} [BEq α]

theorem lookup_mem [LawfulBEq α] {k : α} {v : γ} {l : List (α × γ)} (h : l.lookup k = some v) :
    (k, v) ∈ l := by
  obtain ⟨pre, post, rfl, _⟩ := List.lookup_eq_some_iff.mp h
  simp

end CoreJS

end

module

public import Operations.SemanticCut

@[expose] public section

namespace EsmSplit.Approaches.Operations.WriterCut

open SemanticCut

variable {ι κ : Type} {edge : ι → ι → Prop} {D : ι → Prop}

/-- Every completed occurrence's predecessors have completed. -/
def ClosedUnder (edge : ι → ι → Prop) (D : ι → Prop) : Prop :=
  ∀ ⦃x y⦄, edge x y → D y → D x

theorem closedAfter {pre : List ι} (closed : ClosedUnder edge D)
    (legal : Legal edge D pre) : ClosedUnder edge (pre.foldl add D) := by
  induction pre generalizing D with
  | nil => exact closed
  | cons i pre ih =>
    obtain ⟨enabled, rest⟩ := legal
    intro x y xy done
    refine ih (D := add D i) ?_ rest xy done
    intro x y xy done
    rcases done with old | rfl
    · exact Or.inl (closed xy old)
    · exact Or.inl (enabled.2 x xy)

/-- Coverage of the two kinds of dependency that constrain a read.
`pos` is the source ordinal; guard inputs must be included in `reads`. -/
structure OrdersReads (edge : ι → ι → Prop) (pos : ι → Nat)
    (reads writes : ι → κ → Prop) : Prop where
  producer : ∀ {x y k}, pos x < pos y → writes x k → reads y k → edge x y
  clobber : ∀ {x y k}, pos x < pos y → reads x k → writes y k → edge x y

/-- An enabled read sees exactly the source-earlier writers in its cut.
This counts occurrences; a state/value statement additionally needs write and frame laws. -/
theorem writerAtCut {pos : ι → Nat} {reads writes : ι → κ → Prop} {reader writer : ι} {k : κ}
    (deps : OrdersReads edge pos reads writes) (closed : ClosedUnder edge D)
    (enabled : Enabled edge D reader) (read : reads reader k) (write : writes writer k)
    (sameSlot : pos writer = pos reader → writer = reader) :
    D writer ↔ pos writer < pos reader := by
  refine ⟨fun done => ?_, fun lt => enabled.2 writer (deps.producer lt write read)⟩
  apply Classical.byContradiction
  intro late
  by_cases eq : pos writer = pos reader
  · exact enabled.1 (sameSlot eq ▸ done)
  · have later : pos reader < pos writer := by omega
    exact enabled.1 (closed (deps.clobber later read write) done)

end EsmSplit.Approaches.Operations.WriterCut

end

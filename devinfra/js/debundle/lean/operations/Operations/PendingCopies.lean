module

public import Operations.SemanticCut
public import EsmSplit.CoreJS.BindingUpdate

@[expose] public section

namespace EsmSplit.Approaches.Operations.PendingCopies

open CoreJS SemanticCut

/-- All copies read one immutable seed. Each unfinished copy still has a
live writable destination; its old value need not be the initial value. -/
structure Facts {ι : Type} (producer : ι) (reader : ι → Prop) (dest : ι → Addr)
    (src : Addr) (value : Val) (D : ι → Prop) (s : State w) : Prop where
  cold : ¬D producer → s.cellAt src = some ⟨none, false⟩
  live : D producer → s.cellAt src = some ⟨some value, false⟩
  pending : ∀ j, reader j → ¬D j → ∃ old, s.cellAt (dest j) = some ⟨some old, true⟩

variable {ι : Type} {producer i : ι} {reader : ι → Prop} {dest : ι → Addr}
  {src : Addr} {value : Val} {D : ι → Prop} {s t : State w}

/-- A row which frames the seed need only frame the destinations still pending
after that row, not every cell in the store. -/
theorem Facts.keep (h : Facts producer reader dest src value D s) (other : i ≠ producer)
    (seed : t.cellAt src = s.cellAt src)
    (peers : ∀ j, reader j → ¬add D i j → t.cellAt (dest j) = s.cellAt (dest j)) :
    Facts producer reader dest src value (add D i) t where
  cold := fun no => seed.trans (h.cold (fun done => no (.inl done)))
  live := fun done => seed.trans (h.live (done.elim id (fun eq => (other eq.symm).elim)))
  pending := by
    intro j r no
    rw [peers j r no]
    exact h.pending j r (fun done => no (.inl done))

/-- A completed copy assigns its own destination. The full seed binding and
each *other pending* destination survive at their resolved addresses. -/
theorem Facts.copy (h : Facts producer reader dest src value D s) (other : i ≠ producer)
    (seed : src ≠ dest i)
    (apart : ∀ j, reader j → ¬add D i j → dest j ≠ dest i) :
    Facts producer reader dest src value (add D i) {s.assign (dest i) value with region := 0} :=
  h.keep other (s.cellAt_assign_other _ _ _ seed)
    (fun j r no => s.cellAt_assign_other _ _ _ (apart j r no))

/-- Only the actual producer turns the uninitialized seed into the required value. -/
theorem Facts.produce (h : Facts producer reader dest src value D s)
    (seed : t.cellAt src = some ⟨some value, false⟩)
    (peers : ∀ j, reader j → ¬add D producer j → t.cellAt (dest j) = s.cellAt (dest j)) :
    Facts producer reader dest src value (add D producer) t where
  cold := fun no => (no (.inr rfl)).elim
  live := fun _ => seed
  pending := by
    intro j r no
    rw [peers j r no]
    exact h.pending j r (fun done => no (.inl done))

end EsmSplit.Approaches.Operations.PendingCopies
end

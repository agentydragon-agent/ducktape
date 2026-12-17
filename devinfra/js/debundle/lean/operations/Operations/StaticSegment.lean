module

public import Operations.MachineExchange
public import EsmSplit.SegmentOrder

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineExchange

open CoreJS

/-- Reorder original occurrences by proposed target rank, then check the
actual target's statements, captures, and scopes. Uncertified occurrences
act as barriers; two certified writes conflict on the resolved cell. -/
def checkSegments? (us vs : List LinkedUnit) : Option (PLift (EqualRuns us vs)) := do
  let positions := vs.zipIdx.foldl (init := ({} : Std.HashMap Nat Nat))
    fun table (v, i) => table.insert v.id i
  let rank := fun (u : LinkedUnit) => positions[u.id]?.getD 0
  let cell := fun u => (write? u).map Write.cell
  let blocked := fun (a b : LinkedUnit) => cell a = cell b ∨ ((cell a).isNone || (cell b).isNone) = true
  let sorted := us.mergeSort fun a b => rank a ≤ rank b
  let ⟨target⟩ ← (checkOrdered sorted vs).toOption
  if unique : LocationOrder.scan rank (fun _ => true) sorted = true then
    if barriers : LocationOrder.scan rank (fun u => (cell u).isNone) us = true then
      if keys : SegmentOrder.inOrder cell rank {} us = true then
        return ⟨by
          intro w n
          apply Eq.trans _ (target.runs w n)
          have sameCell := (SegmentOrder.inOrder_sound cell rank keys).2
          have walls := (LocationOrder.scan_iff_pairwise ..).mp barriers
          apply SegmentOrder.reorder rank (MachRun w n) (fun x => ?_) blocked (fun a b free tail => ?_)
            us sorted (List.mergeSort_perm _ _).symm
          · apply List.Pairwise.imp _ ((List.pairwise_and_iff).mpr ⟨sameCell, walls⟩)
            intro a b pair h
            exact h.elim pair.1 pair.2
          · simpa using (LocationOrder.scan_iff_pairwise ..).mp unique
          · intro l r eq
            simpa only [MachRun, show x :: l = [x] ++ l from rfl,
              show x :: r = [x] ++ r from rfl, append, eq]
          · cases ha : write? a with
            | none => simp [blocked, cell, ha] at free
            | some wa =>
              cases hb : write? b with
              | none => simp [blocked, cell, hb] at free
              | some wb =>
                have ne : wa.cell ≠ wb.cell := by simpa [blocked, cell, ha, hb] using free
                exact commute wa wb ne [] tail n⟩
  none
where
  MachRun (w : World) (n : Nat) (xs : List LinkedUnit) : M w Unit := Machine.runUnits (n+2) xs

end EsmSplit.Approaches.Operations.MachineExchange
end

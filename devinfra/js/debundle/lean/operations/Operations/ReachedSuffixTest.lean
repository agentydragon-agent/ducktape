module

import Operations.ReachedSuffix

open CoreJS EsmSplit.Approaches.Operations ScheduleFrontier

private theorem checked : ReachedSuffix.Crossing := by
  intro x f ok i j sub inv
  exact (List.pairwise_cons.mp ((scan_sound (ScheduleIndex.checked ok).2).sublist sub)).1 j List.mem_cons_self inv

private def unit (key : Nat) : LinkedUnit := (key, .expr .undef, ⟨[], .undef, none⟩)

public def main : IO Unit := do
  -- Slots 1 and 2 move, but source key 0 belongs to the last slot.
  let a := unit 41
  let b := unit 0
  let idx := ScheduleIndex.ofKeys [1,41,0] [1,0,41]
  let read : Effect := some ⟨[7], [12]⟩
  let writes : Effect := some ⟨[7], [7,13]⟩
  let unrelated : Effect := some ⟨[], [19]⟩
  let _ ← IO.ofExcept (ReachedSuffix.independent @checked idx a b unrelated writes)
  let .error "frontier blocked crossing" := ReachedSuffix.independent @checked idx a b read writes
    | throw (IO.userError "lost captured write/read conflict")
  let .error "no target inversion" := ReachedSuffix.independent @checked
    (ScheduleIndex.ofKeys [1,41,0] [1,41,0]) a b unrelated writes
    | throw (IO.userError "accepted non-inverted pair")
  let .error "absent source crossing" := ReachedSuffix.independent @checked idx (unit 2) b unrelated writes
    | throw (IO.userError "confused absent key 2 with slot 2")

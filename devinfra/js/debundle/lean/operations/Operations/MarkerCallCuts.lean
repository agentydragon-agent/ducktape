module

public import Operations.ProjectedSchedule

public section

namespace EsmSplit.Approaches.Operations.MarkerCallCuts

open CoreJS SemanticCut ProjectedSchedule

private inductive At {w : World} (s seeded hoisted snapped : State w) : (Nat → Prop) → State w → Prop where
  | start : At s seeded hoisted snapped (fun _ => False) s
  | seed : At s seeded hoisted snapped (add (fun _ => False) 0) seeded
  | hoist : At s seeded hoisted snapped (add (add (fun _ => False) 0) 1) hoisted
  | snap : At s seeded hoisted snapped (add (add (add (fun _ => False) 0) 1) 2) snapped
  | done {E t} (hit : E 3 ∨ E 4) : At s seeded hoisted snapped E t

/-- One final inversion. Neither executed suffix row can leave another swap enabled.
In particular this shape does not ask a writer to commute with the common snapshot. -/
def cuts (p : Plan) (source : p.source = [0,1,2,3,4])
    (ranks : [p.rank 0,p.rank 1,p.rank 2,p.rank 3,p.rank 4] = [1,2,3,5,4])
    (ordered : ∀ i j, i < j → p.rank i ≤ p.rank j → p.edge i j)
    {w : World} {row : Nat → LinkedUnit} {run : List LinkedUnit → M w Unit} {s zero one two : State w}
    (seed : ∀ t, run [row 0] s = .ok () t → t = zero)
    (hoist : ∀ t, run [row 1] zero = .ok () t → t = one)
    (snap : ∀ t, run [row 2] one = .ok () t → t = two)
    (swap : run [row 3,row 4] two = run [row 4,row 3] two) : Cuts p row run s := by
  simp only [List.cons.injEq, and_true] at ranks
  obtain ⟨r0,r1,r2,r3,r4⟩ := ranks
  have e01 := ordered 0 1 (by decide) (by omega)
  have e12 := ordered 1 2 (by decide) (by omega)
  have e23 := ordered 2 3 (by decide) (by omega)
  have e24 := ordered 2 4 (by decide) (by omega)
  refine ⟨At s zero one two, .start, ?_, ?_⟩
  · intro x hx E t u en atCut hit
    rw [source] at hx
    simp only [List.mem_cons, List.not_mem_nil, or_false] at hx
    cases atCut with
    | start =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · rw [seed _ hit]; exact .seed
      all_goals exact (en.2 _ (by assumption)).elim
    | seed =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · exact (en.1 (.inr rfl)).elim
      · rw [hoist _ hit]; exact .hoist
      · exact ((by decide : ¬ (False ∨ (1:Nat) = 0)) (en.2 1 e12)).elim
      · exact ((by decide : ¬ (False ∨ (2:Nat) = 0)) (en.2 2 e23)).elim
      · exact ((by decide : ¬ (False ∨ (2:Nat) = 0)) (en.2 2 e24)).elim
    | hoist =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · exact (en.1 (.inl (.inr rfl))).elim
      · exact (en.1 (.inr rfl)).elim
      · rw [snap _ hit]; exact .snap
      · exact ((by decide : ¬ ((False ∨ (2:Nat) = 0) ∨ 2 = 1)) (en.2 2 e23)).elim
      · exact ((by decide : ¬ ((False ∨ (2:Nat) = 0) ∨ 2 = 1)) (en.2 2 e24)).elim
    | snap =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · exact (en.1 (.inl (.inl (.inr rfl)))).elim
      · exact (en.1 (.inl (.inr rfl))).elim
      · exact (en.1 (.inr rfl)).elim
      · exact .done (.inl (.inr rfl))
      · exact .done (.inr (.inr rfl))
    | done h => exact .done (h.elim (fun h => .inl (.inl h)) (fun h => .inr (.inl h)))
  · intro i hi j hj inv _ E t ei ej state
    by_cases rev : j < i
    · exact (ej.1 (ei.2 _ (ordered _ _ rev (Nat.le_of_lt inv)))).elim
    have pair : i = 3 ∧ j = 4 := by
      rw [source] at hi hj
      simp only [List.mem_cons, List.not_mem_nil, or_false] at hi hj
      rcases hi with rfl|rfl|rfl|rfl|rfl <;> rcases hj with rfl|rfl|rfl|rfl|rfl <;> omega
    obtain ⟨rfl,rfl⟩ := pair
    cases state with
    | start => exact (ei.2 _ e23).elim
    | seed => exact (show False by simpa [add] using ei.2 _ e23).elim
    | hoist => exact (show False by simpa [add] using ei.2 _ e23).elim
    | snap => exact swap
    | done h => exact (h.elim ei.1 ej.1).elim

end EsmSplit.Approaches.Operations.MarkerCallCuts

end

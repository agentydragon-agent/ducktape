module

public import Operations.ReachedCallGuard

public section

namespace EsmSplit.Approaches.Operations.TwoCallCuts

open CoreJS ProjectedSchedule SemanticCut ScheduleFrontier

/-- Keep the before-state only while another inversion can still occur.
Once the call, or both peers, have run no further comparison uses it. -/
private inductive AtCut {w : World} (s zero one two : State w) : (Nat → Prop) → State w → Prop where
  | start : AtCut s zero one two (fun _ => False) s
  | seed : AtCut s zero one two (add (fun _ => False) 0) zero
  | hoist : AtCut s zero one two (add (add (fun _ => False) 0) 1) one
  | snapshot : AtCut s zero one two (add (add (add (fun _ => False) 0) 1) 2) two
  | called {E t} (done : E 4) : AtCut s zero one two E t
  | peers {E t} (snap : E 2) (mark : E 3) : AtCut s zero one two E t

/-- Only these two inversions can need a local law in an enabled pair.
Reverse-oriented noncrossings are already forbidden by a predecessor edge. -/
structure Shape (p : Plan) : Prop where
  source : p.source = [0,1,2,3,4]
  seed : p.edge 0 1
  snap : p.edge 1 2
  marker : p.edge 2 3
  call : p.edge 1 4
  pairs : ∀ i ∈ p.source, ∀ j ∈ p.source, p.rank j < p.rank i →
    p.edge j i ∨ ((i = 2 ∨ i = 3) ∧ j = 4)

variable {w : World} {row : Nat → LinkedUnit} {run : List LinkedUnit → M w Unit}
variable {s zero one two : State w}

/-- Successful prefix steps identify the next reached state; a failed
step has no continuation. Both pair laws use the original runner fuel. -/
structure Steps (run : List LinkedUnit → M w Unit) (row : Nat → LinkedUnit) (s zero one two : State w) : Prop where
  seed : ∀ u, run [row 0] s = .ok () u → u = zero
  hoist : ∀ u, run [row 1] zero = .ok () u → u = one
  snap : ∀ u, run [row 2] one = .ok () u → u = two
  acrossSnap : run [row 2,row 4] one = run [row 4,row 2] one
  acrossMark : run [row 3,row 4] two = run [row 4,row 3] two

def cuts {p : Plan} (sh : Shape p) (h : Steps run row s zero one two) : Cuts p row run s where
  I := AtCut s zero one two
  initial := .start
  step := by
    intro x hx E t u en state hit
    rw [sh.source] at hx
    simp only [List.mem_cons, List.not_mem_nil, or_false] at hx
    cases state with
    | called done => exact .called (.inl done)
    | peers sn ma => exact .peers (.inl sn) (.inl ma)
    | start =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · rw [h.seed _ hit]; exact .seed
      · exact (en.2 _ sh.seed).elim
      · exact (en.2 _ sh.snap).elim
      · exact (en.2 _ sh.marker).elim
      · exact (en.2 _ sh.call).elim
    | seed =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · exact (en.1 (.inr rfl)).elim
      · rw [h.hoist _ hit]; exact .hoist
      · exact (show False by simpa [add] using en.2 _ sh.snap).elim
      · exact (show False by simpa [add] using en.2 _ sh.marker).elim
      · exact (show False by simpa [add] using en.2 _ sh.call).elim
    | hoist =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · exact (en.1 (.inl (.inr rfl))).elim
      · exact (en.1 (.inr rfl)).elim
      · rw [h.snap _ hit]; exact .snapshot
      · exact (show False by simpa [add] using en.2 _ sh.marker).elim
      · exact .called (.inr rfl)
    | snapshot =>
      rcases hx with rfl|rfl|rfl|rfl|rfl
      · exact (en.1 (.inl (.inl (.inr rfl)))).elim
      · exact (en.1 (.inl (.inr rfl))).elim
      · exact (en.1 (.inr rfl)).elim
      · exact .peers (.inl (.inr rfl)) (.inr rfl)
      · exact .called (.inr rfl)
  pair := by
    intro i hi j hj inv _ E t ei ej state
    obtain rev | ⟨(rfl|rfl),rfl⟩ := sh.pairs i hi j hj inv
    · exact (ej.1 (ei.2 _ rev)).elim
    · cases state with
      | called done => exact (ej.1 done).elim
      | peers sn _ => exact (ei.1 sn).elim
      | start => exact (ei.2 _ sh.snap).elim
      | seed => exact (show False by simpa [add] using ei.2 _ sh.snap).elim
      | hoist => exact h.acrossSnap
      | snapshot => exact (ei.1 (.inr rfl)).elim
    · cases state with
      | called done => exact (ej.1 done).elim
      | peers _ ma => exact (ei.1 ma).elim
      | start => exact (ei.2 _ sh.marker).elim
      | seed => exact (show False by simpa [add] using ei.2 _ sh.marker).elim
      | hoist => exact (show False by simpa [add] using ei.2 _ sh.marker).elim
      | snapshot => exact h.acrossMark

theorem both {p : Plan} (sh : Shape p) (n : Nat)
    (e : Steps (runUnits n) row s zero one two)
    (m : Steps (Machine.runUnits n) row s zero one two) :
    runUnits n (p.source.map row) s = runUnits n (p.target.map row) s ∧
    Machine.runUnits n (p.source.map row) s = Machine.runUnits n (p.target.map row) s :=
  ⟨ProjectedSchedule.eval n (cuts sh e), ProjectedSchedule.machine n (cuts sh m)⟩

end EsmSplit.Approaches.Operations.TwoCallCuts

end

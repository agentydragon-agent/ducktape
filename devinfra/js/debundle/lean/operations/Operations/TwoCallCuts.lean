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

/-- A common plan can supply the ordered edges directly. No new effect
classifier or motion decision is needed to specialize the cut invariant. -/
theorem ofRanks (p : Plan) (src : p.source = [0,1,2,3,4])
    (ranks : [p.rank 0,p.rank 1,p.rank 2,p.rank 3,p.rank 4] = [1,2,4,5,3])
    (ordered : ∀ i j, i < j → p.rank i ≤ p.rank j → p.edge i j) : Shape p := by
  simp only [List.cons.injEq, and_true] at ranks
  obtain ⟨a,b,c,d,e⟩ := ranks
  refine ⟨src, ordered _ _ (by decide) (by omega), ordered _ _ (by decide) (by omega),
    ordered _ _ (by decide) (by omega), ordered _ _ (by decide) (by omega), ?_⟩
  intro i hi j hj inv
  rw [src] at hi hj
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hi hj
  rcases hi with rfl|rfl|rfl|rfl|rfl <;> rcases hj with rfl|rfl|rfl|rfl|rfl <;>
    first | omega | exact .inl (ordered _ _ (by decide) (by omega)) | simp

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

/-- A singleton equality needs only its successful post-state, independently
of where the runner cuts off. -/
theorem reached {v : Res w Unit} {t u : State w} {short : Prop} [Decidable short]
    (step : v = if short then .fuel else .ok () t) (hit : v = .ok () u) : u = t := by
  rw [step] at hit
  split at hit <;> cases hit
  rfl

/-- Keep the original hoist in the plan. At low fuel it cannot produce a
successful step; otherwise filtering this single inert row leaves the root. -/
theorem hoistStep (a : LinkedUnit) (idle : a.stmt.inert = true)
    (pureStart : OrderedMachine.pureStart [a] = true)
    {t : State w} (root : t.region = 0) (n : Nat) :
    (∀ u, runUnits n [a] t = .ok () u → u = t) ∧
    (∀ u, Machine.runUnits n [a] t = .ok () u → u = t) := by
  constructor
  · intro u hit
    cases n with
    | zero => contradiction
    | succ k =>
      rw [HoistedFunctionLink.runUnits_filter_inert k [a] t root] at hit
      simp only [List.filter_cons, idle, Bool.not_true, Bool.false_eq_true, ↓reduceIte, List.filter_nil] at hit
      change Res.ok () t = Res.ok () u at hit
      exact (Res.ok.inj hit).2.symm
  · intro u hit
    by_cases low : n < 2
    · rw [OrderedMachine.runUnits_lowFuel n low (fun _ => pureStart)] at hit
      contradiction
    · obtain ⟨k,rfl⟩ : ∃ k, n = k+2 := ⟨n-2, by omega⟩
      rw [OrderedMachine.filter_inert k [a] t root] at hit
      simp only [List.filter_cons, idle, Bool.not_true, Bool.false_eq_true, ↓reduceIte, List.filter_nil] at hit
      change Res.ok () t = Res.ok () u at hit
      exact (Res.ok.inj hit).2.symm

end EsmSplit.Approaches.Operations.TwoCallCuts

end

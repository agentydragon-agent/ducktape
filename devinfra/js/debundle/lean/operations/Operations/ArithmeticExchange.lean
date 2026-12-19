module

public import Operations.ArithmeticAudit
public import Operations.ScalarSchedule

@[expose] public section

namespace EsmSplit.Approaches.Operations.ArithmeticExchange

open CoreJS CoreJS.LinkedBehavior ArithmeticPlacement ScheduleFrontier

/-- Writes within a row keep their actual order; in particular a nested assignment
precedes initialization of the declaration's own cell. -/
def applyWrites (s : State w) : List (Addr × Val) → State w
  | [] => s
  | (a,v) :: ws => applyWrites (s.assign a v) ws

def commitWrites (s : State w) (ws : List (Addr × Val)) : State w :=
  {applyWrites s ws with region := 0}

private theorem assignPast (s : State w) (a : Addr) (v : Val) (ys : List (Addr × Val))
    (sep : ∀ y ∈ ys, a ≠ y.1) :
    applyWrites (s.assign a v) ys = (applyWrites s ys).assign a v := by
  induction ys generalizing s with
  | nil => rfl
  | cons y ys ih =>
    rcases y with ⟨b,u⟩
    simp only [applyWrites]
    rw [s.assign_comm a b v u (sep _ List.mem_cons_self)]
    exact ih _ (fun z hz => sep z (List.mem_cons_of_mem _ hz))

private theorem applyComm (s : State w) (xs ys : List (Addr × Val))
    (sep : ∀ x ∈ xs, ∀ y ∈ ys, x.1 ≠ y.1) :
    applyWrites (applyWrites s xs) ys = applyWrites (applyWrites s ys) xs := by
  induction xs generalizing s with
  | nil => rfl
  | cons x xs ih =>
    rcases x with ⟨a,v⟩
    simp only [applyWrites]
    rw [ih _ (fun z hz => sep z (List.mem_cons_of_mem _ hz)),
      assignPast _ _ _ _ (sep _ List.mem_cons_self)]

private theorem reset (s : State w) (ws : List (Addr × Val)) :
    applyWrites {s with region := 0} ws = {applyWrites s ws with region := 0} := by
  induction ws generalizing s with
  | nil => rfl
  | cons x xs ih => exact ih (s.assign x.1 x.2)

theorem commitComm (s : State w) (xs ys : List (Addr × Val))
    (sep : ∀ x ∈ xs, ∀ y ∈ ys, x.1 ≠ y.1) :
    commitWrites (commitWrites s xs) ys = commitWrites (commitWrites s ys) xs := by
  simp only [commitWrites, reset, applyComm s xs ys sep]

private theorem untouched (s : State w) (a : Addr) (ws : List (Addr × Val))
    (fresh : ∀ x ∈ ws, x.1 ≠ a) : (commitWrites s ws).cellAt a = s.cellAt a := by
  change (applyWrites s ws).cellAt a = _
  induction ws generalizing s with
  | nil => rfl
  | cons x xs ih =>
    exact (ih _ (fun z hz => fresh z (List.mem_cons_of_mem _ hz))).trans
      (s.cellAt_assign_other x.1 x.2 a (Ne.symm (fresh x List.mem_cons_self)))

private theorem one {s u} (b : Budget s [u]) : Row s u b.next b.depth := by
  obtain ⟨_,depth,rs⟩ := b
  cases rs with
  | cons h tail => cases tail; simpa using h

private theorem two {s u v} (a : Budget s [u]) (b : Budget a.next [v]) :
    Rows s [u,v] b.next (max a.depth b.depth) := by
  simpa using Rows.cons (one a) (.cons (one b) .nil)

private theorem machinePair {s u v} (a : Budget s [u]) (b : Budget a.next [v]) (w d n) :
    Machine.runUnits n [u,v] (linkState w d s) =
      if n < max a.threshold b.threshold then .fuel else .ok () (linkState w d b.next) := by
  rw [show [u,v] = [u] ++ [v] from rfl,
    OrderedRows.append (Machine.runUnits n) (Machine.execStmt n) (fun _ _ => rfl) rfl,
    M.bind_apply, a.toPrefixBudget.run n w trivial d]
  by_cases low : n < a.threshold
  · rw [ite_eq_left low, ite_eq_left (show n < max a.threshold b.threshold by omega)]
  · rw [ite_eq_right low]
    change Machine.runUnits n [v] (linkState w d a.next) = _
    rw [b.toPrefixBudget.run n w trivial d]
    simp only [show (n < max a.threshold b.threshold) ↔ n < b.threshold by omega]

/-- The row transport law. The transcript contains *values* as well as addresses.
A frame on untouched cells by itself does not characterize the final state. -/
structure Frame {s u} (b : Budget s [u]) (access : Access) : Prop where
  writes : ∃ ws : List (Addr × Val),
    (∀ x ∈ ws, ScalarSchedule.key x.1 ∈ access.writes) ∧
    b.next = commitWrites s ws ∧
    ∀ t : State World.probe,
      (∀ a, ScalarSchedule.key a ∈ access.reads ++ access.writes → t.cellAt a = s.cellAt a) →
      ∃ next : Budget t [u], next.next = commitWrites t ws ∧
        next.depth = b.depth ∧ next.threshold = b.threshold

/-- Convert a row's ordered address list and single RHS value into its concrete writes. -/
theorem commitValue (s : State w) (xs : List Addr) (v : Val) :
    commitWrites s (xs.map (fun a => (a,v))) =
      {xs.foldl (fun t a => t.assign a v) s with region := 0} := by
  have eq (t : State w) (ys : List Addr) :
      applyWrites t (ys.map (fun a => (a,v))) = ys.foldl (fun st a => st.assign a v) t := by
    induction ys generalizing t with
    | nil => rfl
    | cons a ys ih => exact ih (t.assign a v)
  exact congrArg (fun t : State w => {t with region := 0}) (eq s xs)

/-- Adapt a fixed arithmetic RHS and its ordered destinations. The transport
producer can work entirely in linked addresses; the scanner uses their keys. -/
theorem frameOfValue {s u} {acc : Access} (b : Budget s [u]) (reads writes : List Addr) (value : Val)
    (readKeys : ∀ a ∈ reads, ScalarSchedule.key a ∈ acc.reads)
    (writeKeys : ∀ a ∈ writes, ScalarSchedule.key a ∈ acc.writes)
    (reference : b.next = {writes.foldl (fun (t : State World.probe) a => t.assign a value) s with region := 0})
    (move : ∀ t : State World.probe, (∀ a ∈ reads ++ writes, t.cellAt a = s.cellAt a) →
      ∃ b' : Budget t [u],
        b'.next = {writes.foldl (fun st a => st.assign a value) t with region := 0} ∧
        b'.depth = b.depth ∧ b'.threshold = b.threshold) : Frame b acc := by
  refine ⟨writes.map (fun a => (a,value)), ?_, reference.trans (commitValue ..).symm, ?_⟩
  · intro x h
    obtain ⟨a,ha,rfl⟩ := List.mem_map.mp h
    exact writeKeys a ha
  · intro t same
    obtain ⟨b',post,depth,cost⟩ := move t fun a h => same a
      ((List.mem_append.mp h).elim (fun hr => List.mem_append_left _ (readKeys a hr))
        (fun hw => List.mem_append_right _ (writeKeys a hw)))
    exact ⟨b', post.trans (commitValue ..).symm, depth, cost⟩

/-- The exchange field uses only proofs from the two enabled singleton rows.
There is no pair interpreter or replay of a proposed schedule. -/
theorem comparison {s u v la ra} (l : Budget s [u]) (r : Budget s [v])
    (lf : Frame l la) (rf : Frame r ra) (ind : Independent (some la) (some ra)) :
    Comparison s [u,v] [v,u] := by
  obtain ⟨_,_,eq₁,eq₂,readSafe,writeSafe⟩ := ind
  cases eq₁; cases eq₂
  obtain ⟨xs,lw,ln,lt⟩ := lf.writes
  obtain ⟨ys,rw',rn,rt⟩ := rf.writes
  obtain ⟨r',postR,depthR,costR⟩ := rt l.next (by
    intro a ha
    rw [ln]
    apply untouched
    intro x hx eq
    have key := lw x hx
    rw [eq] at key
    rcases List.mem_append.mp ha with h | h
    · exact readSafe _ h key
    · exact (writeSafe _ h).2 key)
  obtain ⟨l',postL,depthL,costL⟩ := lt r.next (by
    intro a ha
    rw [rn]
    apply untouched
    intro y hy eq
    have key := rw' y hy
    rw [eq] at key
    exact (List.mem_append.mp ha).elim (writeSafe _ key).1 (writeSafe _ key).2)
  have same : r'.next = l'.next := by
    rw [postR, postL, ln, rn]
    apply commitComm
    intro x hx y hy eq
    exact (writeSafe _ (rw' y hy)).2 (eq ▸ lw x hx)
  refine ⟨⟨_,_,two l r', ?_⟩, ?_⟩
  · rw [same, depthR, Nat.max_comm]
    simpa only [depthL] using two r l'
  · intro w d n
    rw [machinePair l r', machinePair r l', costR, costL, Nat.max_comm l.threshold, same]

/-- Fill Guards.exchange from any enabled-singleton provider, e.g. the two
budgets already supplied by Guards.advance. Access coverage is a row fact,
independent of the candidate rank and the dynamic state. -/
theorem forPlan {p : ProjectedSchedule.Plan} {row : Nat → LinkedUnit}
    {P : (Nat → Prop) → State World.probe → Prop}
    (ready : ∀ i ∈ p.source, ∀ E s, SemanticCut.Enabled p.edge E i → P E s → Nonempty (Budget s [row i]))
    (framed : ∀ i ∈ p.source, ∀ acc, p.effect i = some acc →
      ∀ {s} (b : Budget s [row i]), Frame b acc)
    (i) (hi : i ∈ p.source) (j) (hj : j ∈ p.source) (_inv : p.rank j < p.rank i)
    (ind : Independent (p.effect i) (p.effect j)) (E s)
    (ei : SemanticCut.Enabled p.edge E i) (ej : SemanticCut.Enabled p.edge E j) (live : P E s) :
    Comparison s [row i,row j] [row j,row i] := by
  obtain ⟨l⟩ := ready i hi E s ei live
  obtain ⟨r⟩ := ready j hj E s ej live
  obtain ⟨la,ra,hl,hr,hrd,hwr⟩ := ind
  exact comparison l r (framed i hi la hl l) (framed j hj ra hr r) ⟨_,_,rfl,rfl,hrd,hwr⟩

end EsmSplit.Approaches.Operations.ArithmeticExchange

end

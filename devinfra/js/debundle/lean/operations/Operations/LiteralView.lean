module

public import Operations.CommonValidator

public section

namespace EsmSplit.Approaches.Operations.LiteralView

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier ScalarSchedule AlignedScalarRows CommonValidator

private inductive Kind where
  | literal | idle | other
deriving BEq

private def kind (u : LinkedUnit) : Kind :=
  if u.stmt.inert then .idle
  else if (ScalarFrames.Write.check? u).isSome then .literal else .other

/-- Target slots are visited in target order. Every nonliteral is a separator:
all earlier slots must be smaller; all later ones must be larger. No cell
keys or frontier verdict enter this choice of proof. -/
def eligible (literal : Nat → Bool) (floor high : Nat) : List Nat → Bool
  | [] => true
  | i :: rest =>
    if i < floor then false
    else if literal i then eligible literal floor (max high (i+1)) rest
    else if i < high then false
    else eligible literal (i+1) (i+1) rest

/-- The preselection never bypasses a literal proof because of a fixed
opaque prefix: in a target list only an inverted pair needs two literals.
Apply also to the list with its inert slots removed. -/
theorem eligible_of_pairwise {lit : Nat → Bool} {xs : List Nat}
    (order : xs.Pairwise (fun i j => i < j ∨ (lit i = true ∧ lit j = true))) :
    eligible lit 0 0 xs = true := by
  suffices go : ∀ (floor high : Nat), (∀ j ∈ xs, floor ≤ j) →
      (∀ j ∈ xs, lit j = false → high ≤ j) → eligible lit floor high xs = true by
    exact go 0 0 (by intros; omega) (by intros; omega)
  induction xs with
  | nil => intros; rfl
  | cons i xs ih =>
    obtain ⟨before,rest⟩ := List.pairwise_cons.mp order
    intro floor high lower upper
    have hi := lower i List.mem_cons_self
    simp only [eligible, ite_eq_right (Nat.not_lt.mpr hi)]
    cases mark : lit i with
    | true =>
      simp only [ite_true]
      apply ih rest _ _ (fun j hj => lower j (List.mem_cons_of_mem _ hj))
      intro j hj nonlit
      have lt := (before j hj).resolve_right (fun h => by simp [nonlit] at h)
      have bound := upper j (List.mem_cons_of_mem _ hj) nonlit
      omega
    | false =>
      have safe := upper i List.mem_cons_self mark
      simp only [Bool.false_eq_true, ite_false, ite_eq_right (Nat.not_lt.mpr safe)]
      have lt (j) (hj : j ∈ xs) := (before j hj).resolve_right (fun h => by simp [mark] at h)
      exact ih rest _ _ (fun j hj => lt j hj) (fun j hj _ => lt j hj)

private def active (r : Nat → LinkedUnit) (xs : List Nat) := xs.filter fun i => !(r i).stmt.inert

private theorem filtered (r : Nat → LinkedUnit) (xs : List Nat) :
    (xs.map r).filter (fun u => !u.stmt.inert) = (active r xs).map r := by
  induction xs with
  | nil => rfl
  | cons i xs ih => by_cases idle : (r i).stmt.inert = true <;> simp_all [active]

/-- The active execution restores the full low-fuel start, including an
all-inert nonempty program. Use row-equivalence only at the linked root. -/
private theorem liftRuns {a b : List LinkedUnit} (perm : a.Perm b)
    (start : OrderedMachine.sameStart a b = true) (s : State w) (root : s.region = 0)
    (eval : ∀ n, runUnits n (a.filter (fun u => !u.stmt.inert)) s =
      runUnits n (b.filter (fun u => !u.stmt.inert)) s)
    (machine : ∀ n, Machine.runUnits n (a.filter (fun u => !u.stmt.inert)) s =
      Machine.runUnits n (b.filter (fun u => !u.stmt.inert)) s) (n : Nat) :
    runUnits n a s = runUnits n b s ∧ Machine.runUnits n a s = Machine.runUnits n b s := by
  have len := perm.length_eq
  constructor
  · cases n with
    | zero => cases a <;> cases b <;> first | rfl | simp at len
    | succ k => rw [HoistedFunctionLink.runUnits_filter_inert k a s root,
        HoistedFunctionLink.runUnits_filter_inert k b s root, eval]
  · apply OrderedMachine.runUnits_from_two _ _ n (fun _ => start)
    · cases a <;> cases b <;> simp_all
    · intro k
      rw [OrderedMachine.filter_inert k a s root, OrderedMachine.filter_inert k b s root, machine]

private theorem ordered {r : Nat → LinkedUnit} {src dst : List Nat}
    (ok : (ScheduleIndex.ofKeys src dst).validate (effect ∘ r ∘ ScheduleIndex.slot src.toArray) = true)
    (s : State w) (n : Nat) :
    runUnits n (src.map r) s = runUnits n (dst.map r) s ∧
    Machine.runUnits n (src.map r) s = Machine.runUnits n (dst.map r) s := by
  let x := ScheduleIndex.ofKeys src dst
  let u := r ∘ ScheduleIndex.slot src.toArray
  let p := ArithmeticCuts.plan ok
  have cover := (ScheduleIndex.checked ok).1
  have left : p.source.map u = src.map r := by
    rw [← List.map_map]; exact congrArg (List.map r) cover.left
  have right : p.target.map u = dst.map r := by
    rw [← List.map_map]; exact congrArg (List.map r) cover.right
  have cuts (run : List LinkedUnit → M w Unit)
      (swap : ∀ {a b : LinkedUnit} (l : ScalarFrames.Write a) (m : ScalarFrames.Write b),
        l.cell ≠ m.cell → ∀ t : State w, run [a,b] t = run [b,a] t) : ProjectedSchedule.Cuts p u run s := by
    refine ⟨fun _ _ => True,trivial,by intros; trivial,?_⟩
    intro i _ j _ _ ind E t _ _ _
    obtain ⟨l,m,ne⟩ := separate (u := u i) (v := u j) ind
    exact swap l m ne t
  rw [← left, ← right]
  exact ⟨ProjectedSchedule.eval n (cuts _ (fun l m ne => l.evaluator m ne n)),
    ProjectedSchedule.machine n (cuts _ (fun l m ne => l.machine m ne n))⟩

private def projected (pair : CheckedProbePair p q) (aligned : Alignment pair) : Except String (View p q) := do
  let r := row pair
  let src := source pair
  let dst := target pair
  let .isTrue start := decEq (OrderedMachine.sameStart (src.map r) (dst.map r)) true |
    throw "different first machine transition"
  let a := active r src
  let b := active r dst
  let x := ScheduleIndex.ofKeys a b
  let ⟨keys⟩ ← x.checkKeys
  return ⟨x, keys, effect ∘ r ∘ ScheduleIndex.slot a.toArray, fun ok => do
    have runs (w : World) (d : Display) (n : Nat) :
        let s := linkState w d pair.before.ready
        runUnits n (src.map r) s = runUnits n (dst.map r) s ∧
        Machine.runUnits n (src.map r) s = Machine.runUnits n (dst.map r) s := by
      apply liftRuns (aligned.order.map r) start (linkState w d pair.before.ready) pair.before.ready_root _ _ n
      · intro k; rw [filtered, filtered]; exact (ordered ok _ k).1
      · intro k; rw [filtered, filtered]; exact (ordered ok _ k).2
    return ⟨fun _ => AlignedScalarRows.exactLayout aligned fun w _ d n => (runs w d n).1,
      fun w d n => AlignedScalarRows.checkpoint aligned w d n (runs w d n).2⟩⟩

def choose (pair : CheckedProbePair p q) (a : Alignment pair) (keys : (slots pair).check = true)
    (guarded : Unit → Summary pair) : Except String (View p q) := do
  let u := unitAt pair
  let x := slots pair
  let kinds := Array.ofFn fun i : Fin x.sourceKeys.size => kind (u i.val)
  let tag := fun i : Nat => kinds[i]?.getD .other
  let lit := fun i => tag i == .literal
  if eligible lit 0 0 x.target then
    return ⟨x, keys, effects pair, fun ok => do
      let h : ScalarSchedule.Witness pair := ⟨a,ok⟩
      return ⟨h.exactLayout, h.checkpoint⟩⟩
  if eligible lit 0 0 (x.target.filter fun i => tag i != .idle) then return ← projected pair a
  return (guarded ()).view a keys

end EsmSplit.Approaches.Operations.LiteralView

end

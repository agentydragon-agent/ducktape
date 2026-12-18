module

public import Operations.ScalarSchedule
public import EsmSplit.CoreJS.OrderedRun

@[expose] public section
namespace EsmSplit.Approaches.Operations.MixedCrossing

open CoreJS CoreJS.LinkedBehavior AlignedScalarRows ScheduleFrontier ScalarFrames

variable {pair : CheckedProbePair p q}

def active (r : Nat → LinkedUnit) (xs : List Nat) := xs.filter fun i => !(r i).stmt.inert

private theorem filtered (r : Nat → LinkedUnit) (xs : List Nat) :
    (xs.map r).filter (fun u => !u.stmt.inert) = (active r xs).map r := by
  induction xs with
  | nil => rfl
  | cons i xs ih => by_cases idle : (r i).stmt.inert = true <;> simp_all [active]

def slots (pair : CheckedProbePair p q) :=
  ScheduleIndex.ofKeys (active (row pair) (source pair)) (active (row pair) (target pair))

def unitAt (pair : CheckedProbePair p q) := row pair ∘ ScheduleIndex.slot (slots pair).sourceKeys

structure Witness (pair : CheckedProbePair p q) : Prop where
  aligned : Alignment pair
  start : OrderedMachine.sameStart ((source pair).map (row pair)) ((target pair).map (row pair)) = true
  scanned : (slots pair).validate (ScalarSchedule.effect ∘ unitAt pair) = true

def check (pair : CheckedProbePair p q) : Except String (PLift (Witness pair)) := do
  let ⟨a⟩ ← AlignedScalarRows.check pair
  if s : OrderedMachine.sameStart ((source pair).map (row pair)) ((target pair).map (row pair)) then
    if ok : (slots pair).validate (ScalarSchedule.effect ∘ unitAt pair) then
      return ⟨⟨a,s,ok⟩⟩
    else throw "active order conflict"
  else throw "different first machine transition"

private def plan (h : Witness pair) : ProjectedSchedule.Plan where
  source := (slots pair).source
  target := (slots pair).target
  rank := (slots pair).rank
  effect := ScalarSchedule.effect ∘ unitAt pair
  edge := fun _ _ => False
  accepted := ScheduleIndex.accepted h.scanned
  legal := ScalarSchedule.legal List.nodup_range (fun _ _ x => x)
  free := fun _ _ _ _ _ _ x => x

private def cuts (h : Witness pair) (run : List LinkedUnit → M w Unit) (s : State w)
    (swap : ∀ {u v} (x : Write u) (y : Write v), x.cell ≠ y.cell → ∀ t : State w,
      run [u,v] t = run [v,u] t) : ProjectedSchedule.Cuts (plan h) (unitAt pair) run s where
  I := fun _ _ => True
  initial := trivial
  step := fun _ _ _ _ _ _ _ _ => trivial
  pair := by
    intro i _ j _ _ ind E t _ _ _
    obtain ⟨x,y,ne⟩ := ScalarSchedule.separate (u := unitAt pair i) (v := unitAt pair j) ind
    exact swap x y ne t

private theorem project (h : Witness pair) :
    (slots pair).source.map (unitAt pair) = ((source pair).map (row pair)).filter (fun u => !u.stmt.inert) ∧
    (slots pair).target.map (unitAt pair) = ((target pair).map (row pair)).filter (fun u => !u.stmt.inert) := by
  have cover := (ScheduleIndex.checked h.scanned).1
  constructor
  · rw [filtered, unitAt, ← List.map_map, cover.left]
    simp [slots, ScheduleIndex.ofKeys]
  · rw [filtered, unitAt, ← List.map_map, cover.right]
    simp [slots, ScheduleIndex.ofKeys]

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

theorem Witness.runs (h : Witness pair) (w : World) (d : Display) (n : Nat) :
    let a := (source pair).map (row pair)
    let b := (target pair).map (row pair)
    let s := linkState w d pair.before.ready
    runUnits n a s = runUnits n b s ∧ Machine.runUnits n a s = Machine.runUnits n b s := by
  apply liftRuns (h.aligned.order.map (row pair)) h.start (linkState w d pair.before.ready) pair.before.ready_root _ _ n
  · intro k
    rw [← (project h).1, ← (project h).2]
    exact ProjectedSchedule.eval k (cuts h (runUnits k) _ (fun x y ne => x.evaluator y ne k))
  · intro k
    rw [← (project h).1, ← (project h).2]
    exact ProjectedSchedule.machine k (cuts h (Machine.runUnits k) _ (fun x y ne => x.machine y ne k))

def Witness.exactLayout (h : Witness pair) (ps : List HostPromise) : FixedLayout.Exact ps p q :=
  AlignedScalarRows.exactLayout h.aligned fun w _ d n => (h.runs w d n).1

theorem Witness.checkpoint (h : Witness pair) (w : World) (d : Display) (n : Nat) :
    beforeJobs w d n p = beforeJobs w d n q :=
  AlignedScalarRows.checkpoint h.aligned w d n (h.runs w d n).2

end EsmSplit.Approaches.Operations.MixedCrossing
end

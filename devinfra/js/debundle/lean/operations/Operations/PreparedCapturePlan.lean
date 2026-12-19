module

public import Operations.GuardedPlan
public import Operations.TwoCallCuts
public import Operations.MarkerCallCuts

@[expose] public section

namespace EsmSplit.Approaches.Operations.PreparedCapturePlan

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier ReachedCallEffects ReachedCallGuard

structure Result (p q : Program) where
  layout : FixedLayout.Exact [.ecmascript] p q
  checkpoint : ∀ w d n, beforeJobs w d n p = beforeJobs w d n q

/-- The safe shape only consumes the marker law. Both shapes use the source,
ranks, edge and normalized row map of the actual guarded plan. -/
def cutsFor {p : ProjectedSchedule.Plan} (early : Bool) (src : p.source = [0,1,2,3,4])
    (ranks : [p.rank 0,p.rank 1,p.rank 2,p.rank 3,p.rank 4] =
      (if early then [1,2,4,5,3] else [1,2,3,5,4]))
    (ordered : ∀ i j, i < j → p.rank i ≤ p.rank j → p.edge i j)
    {w : World} {row : Nat → LinkedUnit} {run : List LinkedUnit → M w Unit} {s mid later : State w}
    (seed : ∀ t, run [row 0] s = .ok () t → t = mid)
    (hoist : ∀ t, run [row 1] mid = .ok () t → t = mid)
    (snap : ∀ t, run [row 2] mid = .ok () t → t = later)
    (a : early = true → run [row 2,row 4] mid = run [row 4,row 2] mid)
    (b : run [row 3,row 4] later = run [row 4,row 3] later) : ProjectedSchedule.Cuts p row run s := by
  cases early with
  | true => exact TwoCallCuts.cuts (TwoCallCuts.ofRanks p src ranks ordered) ⟨seed,hoist,snap,a rfl,b⟩
  | false => exact MarkerCallCuts.cuts p src ranks ordered seed hoist snap b

abbrev Diamond (s : State World.probe) (a b : LinkedUnit) := ∀ (w : World) (d : Display) (n : Nat),
  let t := linkState w d s
  runUnits n [a,b] t = runUnits n [b,a] t ∧ Machine.runUnits n [a,b] t = Machine.runUnits n [b,a] t

def crossingAt {x : ScheduleIndex} {f : Nat → Effect} (ok : x.validate f = true) (i : Nat) :
    Except String (PLift (Independent (f i) (f 4))) := do
  let .isTrue sub := (inferInstance : Decidable ([i,4].Sublist x.source)) | throw "peer absent"
  let .isTrue inv := decEq (decide (x.rank 4 < x.rank i)) true | throw "peer not crossed"
  return ⟨crossing ok sub (of_decide_eq_true inv)⟩

def check (pair : CheckedProbePair p q) : Except String (Result p q) := do
  let idx := ScalarSchedule.slots pair
  let row := ScalarSchedule.unitAt pair
  let initial := pair.before.ready
  let .isTrue src := decEq idx.source [0,1,2,3,4] | throw "not five source slots"
  let early := idx.target == [0,1,4,2,3]
  let .isTrue ranks := decEq [idx.rank 0,idx.rank 1,idx.rank 2,idx.rank 3,idx.rank 4]
      (if early then [1,2,4,5,3] else [1,2,3,5,4]) | throw "different target ranks"
  let some first := ScalarFrames.Write.check? (row 0) | throw "missing seed write"
  let s : State World.probe := {initial.assign first.cell first.value with region := 0}
  let .isTrue idle := decEq (row 1).stmt.inert true | throw "missing hoist"
  let .isTrue start := decEq (OrderedMachine.pureStart [row 1]) true | throw "different first tick"
  match hc : row 4, hm : row 3, hs : row 2 with
  | (ci,.decl .const x (.call (.var f) []),env), (mi,.decl .const y rhs,scope), (si,.decl .const z expr,sEnv) =>
    let some marker := MachineIntrinsicBudget.capture? [] s scope y rhs .const | throw "unknown marker"
    let some snapshot := MachineIntrinsicBudget.capture? [] s sEnv z expr .const | throw "unknown snapshot"
    let some r := SharedPrefix.resolve? sEnv z expr | throw "not a lexical snapshot"
    let some ⟨budget, done⟩ := MachineDeclaration.lexicalBudget? s si (kind := .const) (by decide) r |
      throw "missing snapshot budget"
    let .isTrue keepM := (inferInstance : Decidable (r.dest ∉ marker.dest :: marker.source.cells)) |
      throw "snapshot changes marker inputs"
    let laterM := carryPeer marker (afterPeer done keepM marker.dest).bindings
    let table (call : Effect) : Nat → Effect
      | 2 => peerEffects snapshot
      | 3 => peerEffects marker
      | 4 => call
      | _ => none
    let finish {call : Effect} (h : GuardedPlan.Witness pair (table call))
        (snapSwap : early = true → Diamond s (row 2) (row 4))
        (markSwap : Diamond budget.next (row 3) (row 4)) : Result p q := by
      have families (w : World) (d : Display) (n : Nat) :
          Nonempty (ProjectedSchedule.Cuts h.plan row (runUnits n) (linkState w d initial)) ∧
          Nonempty (ProjectedSchedule.Cuts h.plan row (Machine.runUnits n) (linkState w d initial)) := by
        have hs1 := TwoCallCuts.hoistStep (row 1) idle start (t := linkState w d s) rfl n
        have hs2 := peerRuns (kind := .const) (by decide) done w d n
        have snE : ∀ u, runUnits n [row 2] (linkState w d s) = .ok () u → u = linkState w d budget.next := by
          rw [hs]; exact fun _ => TwoCallCuts.reached hs2.1
        have snM : ∀ u, Machine.runUnits n [row 2] (linkState w d s) = .ok () u → u = linkState w d budget.next := by
          rw [hs]; exact fun _ => TwoCallCuts.reached hs2.2
        have ord : ∀ i j, i < j → h.plan.rank i ≤ h.plan.rank j → h.plan.edge i j := fun _ _ lt le => ⟨lt, .inl le⟩
        exact ⟨⟨cutsFor early src ranks ord (fun _ => TwoCallCuts.reached (first.evalStep w n _)) hs1.1 snE
          (fun e => (snapSwap e w d n).1) (markSwap w d n).1⟩,
          ⟨cutsFor early src ranks ord (fun _ => TwoCallCuts.reached (first.machineStep w n _)) hs1.2 snM
          (fun e => (snapSwap e w d n).2) (markSwap w d n).2⟩⟩
      exact ⟨h.exactLayout _ (fun w _ d n => (families w d n).1), fun w d n => by
        obtain ⟨cut⟩ := (families w d n).2
        exact h.checkpoint w d n cut⟩
    if let some wr := Writer.check? s ci env f x then
      let ⟨h⟩ ← GuardedPlan.check pair (table wr.effects)
      let .isFalse safe := decEq early true | throw "accepted crossed writer"
      let some ⟨_,lit⟩ := rhs.literalValue?.attach | throw "writer peer not literal"
      let .isTrue empty := decEq marker.source.cells [] | throw "marker reads cells"
      let .isTrue keep := (inferInstance : Decidable (r.dest ∉ [wr.src,wr.call.cell])) | throw "lost writer guard"
      let later := carryWriter wr (afterPeer done keep wr.call.fn)
      let ⟨im⟩ ← crossingAt h.ok 3
      have guard : Independent (effect [] [marker.dest]) wr.effects := by
        change Independent (peerEffects marker) wr.effects at im
        simpa [peerEffects, empty] using im
      have m := writer (j := mi) later laterM.bound lit guard
      return finish h (fun e => (safe e).elim) (by
        rw [hc,hm]; intro w d n
        have both := ReachedCallCut.pair m rfl rfl (w := w) (d := d) rfl n
        exact ⟨both.1.symm,both.2.symm⟩)
    else
      let some c := SharedPrefix.callee? s env f | throw "unrecognized reader"
      let some ⟨dst, bound⟩ := (env.vars.lookup x).attach | throw "missing result"
      let .isFalse ne := decEq c.src dst | throw "dispatch aliases result"
      let ⟨h⟩ ← GuardedPlan.check pair (table (readerEffects c dst))
      let .isTrue keep := (inferInstance : Decidable (r.dest ∉ c.src :: c.summary.cells)) | throw "lost reader guard"
      let later := carryReader c (afterPeer done keep c.fn)
      let ⟨im⟩ ← crossingAt h.ok 3
      have m := reader (i := ci) (j := mi) later bound ne laterM im
      let markSwap : Diamond budget.next (row 3) (row 4) := by
        rw [hc,hm]; intro w d n
        have both := ReachedCallCut.pair m rfl rfl (w := w) (d := d) rfl n
        exact ⟨both.1.symm,both.2.symm⟩
      if e : early = true then
        let ⟨isnap⟩ ← crossingAt h.ok 2
        have a := reader (i := ci) (j := si) c bound ne snapshot isnap
        return finish h (by
          intro _; rw [hc,hs]; intro w d n
          have both := ReachedCallCut.pair a rfl rfl (w := w) (d := d) rfl n
          exact ⟨both.1.symm,both.2.symm⟩) markSwap
      else return finish h (fun eq => (e eq).elim) markSwap
  | _, _, _ => throw "unrecognized normalized rows"

end EsmSplit.Approaches.Operations.PreparedCapturePlan

end

module

public import Operations.AlignedScalarRows
public import Operations.ConstantCallPlacement

@[expose] public section

namespace EsmSplit.Approaches.Operations.ReachedCallAlignment

open CoreJS CoreJS.LinkedBehavior AlignedScalarRows

/-- Keep both actual linked orders. The normalized rows use the source scopes;
alignment proves these scopes agree with each real occurrence where needed. -/
structure Prepared (pair : CheckedProbePair p q) where
  aligned : Alignment pair
  a : LinkedUnit
  us : List LinkedUnit
  b : LinkedUnit
  vs : List LinkedUnit
  left : (source pair).map (row pair) = a :: us
  right : (target pair).map (row pair) = b :: vs
  exchange : ConstantCallPlacement.Runs pair.before.ready
    (OrderedMachine.activeRows (a :: us)) (OrderedMachine.activeRows (b :: vs))
  start : OrderedMachine.sameStart (a :: us) (b :: vs) = true

/-- Collect the premises of one saved exchange; this does not search for a sequence of swaps. -/
def prepare (pair : CheckedProbePair p q) : Except String (Prepared pair) := do
  let ⟨aligned⟩ ← AlignedScalarRows.check pair
  match left : (source pair).map (row pair), right : (target pair).map (row pair) with
  | a :: us, b :: vs =>
    let some ⟨exchange⟩ := ConstantCallPlacement.exchanged? pair.before.ready
      (OrderedMachine.activeRows (a :: us)) (OrderedMachine.activeRows (b :: vs)) | throw "no saved exchange"
    let .isTrue start := decEq (OrderedMachine.sameStart (a :: us) (b :: vs)) true | throw "different original start"
    return ⟨aligned, a, us, b, vs, left, right, exchange, start⟩
  | _, _ => throw "expected two nonempty schedules"

structure Transfer (ps : List HostPromise) (p q : Program) where
  exactLayout : FixedLayout.Exact ps p q
  checkpoint : ∀ w d n, beforeJobs w d n p = beforeJobs w d n q

/-- Signature of the full reached-call law. Keeping the argument explicit lets
this adapter live on the same base as the law, without copying its proof. -/
abbrev FullLaw := ∀ {s : State World.probe}, s.region = 0 → ∀ {a b : LinkedUnit} {us vs : List LinkedUnit},
  ConstantCallPlacement.Runs s (OrderedMachine.activeRows (a :: us)) (OrderedMachine.activeRows (b :: vs)) →
  OrderedMachine.sameStart (a :: us) (b :: vs) = true → ∀ (w : World) (d : Display) (n : Nat),
  runUnits n (a :: us) (linkState w d s) = runUnits n (b :: vs) (linkState w d s) ∧
  Machine.runUnits n (a :: us) (linkState w d s) = Machine.runUnits n (b :: vs) (linkState w d s)

/-- Apply the law on the *full* lists at the original fuel. The candidate link
and its scopes may differ from the source link. -/
def Prepared.close {pair : CheckedProbePair p q} (h : Prepared pair) (law : FullLaw) : Transfer ps p q :=
  let runs := law pair.before.ready_root h.exchange h.start
  { exactLayout := AlignedScalarRows.exactLayout h.aligned fun w _ d n => by
      simpa only [h.left, h.right] using (runs w d n).1
    checkpoint := fun w d n => AlignedScalarRows.checkpoint h.aligned w d n (by
      simpa only [h.left, h.right] using (runs w d n).2) }

end EsmSplit.Approaches.Operations.ReachedCallAlignment

end

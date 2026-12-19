module

public import Operations.MachineSegments
public import EsmSplit.CoreJS.SuspendingEquivalence
public import EsmSplit.CoreJS.HostPromise

@[expose] public section

namespace EsmSplit.Approaches.Operations.WeakMapPrefix

open CoreJS CoreJS.LinkedBehavior
open CoreJS.Machine.Suspending

/-- This is the flag passed by the raw request; no reference-world premise is added. -/
theorem binding {w : World} (hw : HostPromise.Worlds [.ecmascript] w) :
    w.StableRead (.binding "WeakMap") (.identity "%WeakMap%") :=
  (hw .ecmascript (by simp)).2.1 _ _ (by decide)

variable {p q : Program} (pair : CheckedProbePair p q)

abbrev rows (link : CheckedLink p World.probe []) := unitsOf link.linked

/-- The cut is immediately after table/key and before alias/pair. Budgets on the
two sides may differ. All state, including FIFO and allocated cells, is retained. -/
def Joins (w : World) (d : Display) : Prop :=
  ∃ (nl nr : Nat) (mid : State w),
    Machine.runUnits nl ((rows pair.before).take 2) (pair.before.forWorld w d).ready = .ok () mid ∧
    Machine.runUnits nr ((rows pair.after).take 2) (pair.after.forWorld w d).ready = .ok () mid

private theorem more {w : World} {n m : Nat} {us : List LinkedUnit} {s mid : State w}
    (hit : Machine.runUnits n us s = .ok () mid) (le : n ≤ m) :
    Machine.runUnits m us s = .ok () mid := by
  have h := Machine.Suspending.runUnits_le (W := w) le us s
  rw [hit] at h
  exact (h.resolve_left (by simp)).symm

private theorem afterTwo {w : World} {n : Nat} {us : List LinkedUnit} {s mid : State w}
    (hit : Machine.runUnits n (us.take 2) s = .ok () mid) :
    Machine.runUnits n us s = Machine.runUnits n (us.drop 2) mid := by
  calc
    _ = Machine.runUnits n (us.take 2 ++ us.drop 2) s := by rw [List.take_append_drop]
    _ = _ := by rw [MachineExchange.append, M.bind_apply, hit]; rfl

/-- At this world and display, any completed result (including a throw in
the drain) can be transported to the other order. No small-fuel equality. -/
theorem endingsAt {w : World} {d : Display} (join : Joins pair w d)
    (tail : MachineExchange.Ordered ((rows pair.before).drop 2) ((rows pair.after).drop 2))
    (result : Res w Unit) : Ends w d p result ↔ Ends w d q result := by
  obtain ⟨nl, nr, mid, l, r⟩ := join
  have above (k : Nat) (hl : nl ≤ k+2) (hr : nr ≤ k+2) :
      Machine.runProgram w d (k+2) p = Machine.runProgram w d (k+2) q := by
    apply run_eq_of_units (pair.before.forWorld w d) (pair.after.forWorld w d)
    change Machine.runUnits _ (rows pair.before) _ = Machine.runUnits _ (rows pair.after) _
    exact (afterTwo (more l hl)).trans ((congrFun (tail.runs w k) mid).trans (afterTwo (more r hr)).symm)
  constructor
  all_goals
    rintro ⟨n, hit, nf⟩
    let k := max n (max nl nr)
    have le : n ≤ k+2 := by dsimp [k]; omega
    have eq := above k (by dsimp [k]; omega) (by dsimp [k]; omega)
    refine ⟨k+2, ?_, nf⟩
    first | exact eq.symm.trans (fuel_mono hit nf le) | exact eq.trans (fuel_mono hit nf le)

/-- Only the first two actual machine rows remain to be justified in every
admitted world and display; the checked suffix and FIFO need no new law. -/
theorem upToStop
    (tail : MachineExchange.Ordered ((rows pair.before).drop 2) ((rows pair.after).drop 2))
    (join : ∀ w, HostPromise.Worlds [.ecmascript] w → ∀ d, Joins pair w d) :
    Equivalent .upToStop (HostPromise.Worlds [.ecmascript]) p q :=
  Equivalent.of_ends fun w hw d result => endingsAt pair (join w hw d) tail result

end EsmSplit.Approaches.Operations.WeakMapPrefix
end

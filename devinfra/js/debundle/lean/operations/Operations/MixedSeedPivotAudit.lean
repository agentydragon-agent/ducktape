module

public import Operations.MixedSeedPivot
public import EsmSplit.CoreJS.LinkedPivotCheck
public import EsmSplit.CoreJS.Scope
public import EsmSplit.CoreJS.ThrowEquivalent
import Operations.LexicalWriteAudit

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

namespace SeedReadPivot

theorem seedRun {s : State w} (bound : env.vars.lookup x = some c) (id n : Nat) (v : Float) :
    runUnit (n+2) env id (.decl .const x (.num v)) s =
      .ok .normal {s.assign c (.num v) with region := 0} :=
  LexicalExchange.write (id := id) (kind := .const) (e := .num v)
    ⟨c, bound, .literal (.num v) rfl⟩ (by decide) rfl n

theorem readRun {s : State w} (bound : env.vars.lookup x = some c)
    (live : s.cellAt c = some ⟨some v, m⟩) (id n : Nat) :
    runUnit (n+2) env id (.expr (.var x)) s = .ok .normal {s with region := 0} := by
  simp only [runUnit, inRegion_result, execStmt, evalExpr, M.bind_apply, readVar, bound, getState,
    State.cellAt] at live ⊢
  rw [live]
  rfl

private theorem window (n : Nat) (ws suffix : List LinkedUnit) (s : State w)
    (idle : ∀ u ∈ ws, unitStep n u s = .ok .normal s) :
    runUnits n (ws ++ suffix) s = runUnits n suffix s := by
  induction ws with
  | nil => rfl
  | cons u us ih =>
    rw [List.cons_append, runUnits_cons_apply, idle u List.mem_cons_self]
    exact ih fun u hu => idle u (List.mem_cons_of_mem _ hu)

/-- The same numeric write precedes both orders. A discarded read needs
only the live cell, which a successful pivot in another region preserves.
An abrupt pivot skips the rest of the schedule. -/
theorem crossReads {s : State World.probe} {seed : Nat} {writer : Env} {x : Name} {v : Float}
    {c : Addr} {b : Binding} {pivot : LinkedUnit} {ws : List LinkedUnit}
    (write : writer.vars.lookup x = some c) (cell : s.cellAt c = some b)
    (away : c.region ≠ pivot.id+1) (owned : localPivotOk pivot = true)
    (w : World) (d : Display) (n : Nat)
    (reads : ∀ u ∈ ws, ∀ t : State w, t.cellAt c = some ⟨some (.num v), b.mutable⟩ →
      unitStep (n+2) u t = .ok .normal {t with region := 0}) :
    runUnits (n+2) ((seed,.decl .const x (.num v),writer) :: (ws ++ [pivot])) (linkState w d s) =
      runUnits (n+2) ((seed,.decl .const x (.num v),writer) :: pivot :: ws) (linkState w d s) := by
  let mid := linkState w d (MixedSeedPivot.reached s c v)
  have live : mid.cellAt c = some ⟨some (.num v), b.mutable⟩ := by
    change (s.assign c (.num v)).cellAt c = _
    rw [State.cellAt_assign_self, cell]
    rfl
  have step := seedRun (s := linkState w d s) write seed n v
  simp only [runUnits_cons_apply (n+2) (seed,.decl .const x (.num v),writer),
    unitStep, LinkedUnit.env, LinkedUnit.stmt, LinkedUnit.id, step]
  change runUnits (n+2) (ws ++ [pivot]) mid = runUnits (n+2) (pivot :: ws) mid
  rw [window _ ws [pivot] mid (fun u hu => reads u hu mid live)]
  simp only [runUnits_cons_apply (n+2) pivot]
  cases ran : unitStep (n+2) pivot mid with
  | ok f t =>
    obtain ⟨H,C,rfl⟩ := (localPivotOk_sound (W := w) owned (n+2)).inRegion_put ran
    let out : State w := {mid.put (pivot.id+1) H C with region := 0}
    have kept : out.cellAt c = mid.cellAt c := by
      change (mid.put (pivot.id+1) H C).cellAt c = _
      rw [State.cellAt_put, ite_eq_right away]
    change runUnits (n+2) [] out = runUnits (n+2) ws out
    simpa only [List.append_nil] using
      (window (n+2) ws [] out (fun u hu => reads u hu out (kept.trans live))).symm
  | _ => rfl

end SeedReadPivot

namespace MixedSeedPivot

/-- At depth three the numeric prefix of a padded read also finishes. -/
private theorem read (h : MachineMixedReads.Reads c u) (live : s.cellAt c = some ⟨some v,m⟩)
    (n : Nat) : unitStep (n+3) u (s : State w) = .ok .normal {s with region := 0} := by
  cases h with
  | bare id x env bound => exact SeedReadPivot.readRun bound live id (n+1)
  | padded id k x env bound =>
    have same : execStmt (n+3) env (.expr (.seq (.num k) (.var x))) =
        (execStmt (n+3) env (.expr (.var x)) : M w Flow) := by
      simp only [execStmt, evalExpr, pure_bind]
    change CoreJS.inRegion id _ s = _
    rw [same]
    exact SeedReadPivot.readRun bound live id (n+1)

theorem Rows.above (h : Rows s us vs) (w : World) (d : Display) (n : Nat) :
    runUnits (n+3) us (linkState w d s) = runUnits (n+3) vs (linkState w d s) := by
  cases h with
  | @swap seed id writer env x name v kind e c b first rest vs write cell reads away owned frame budget operand target =>
    rw [← runUnits_same (n+3) target.same]
    exact SeedReadPivot.crossReads write cell away owned w d (n+1)
      (fun u hu _ live => read (reads u hu) live n)

/-- Observations of non-fuel outcomes can be raised to the common read depth. -/
theorem Rows.holds {pair : CheckedProbePair p q}
    (h : Rows pair.before.ready (unitsOf pair.before.linked) (unitsOf pair.after.linked))
    (initial : pair.before.ready = pair.after.ready) (ps : List HostPromise) :
    Strength.upToStop.Holds (HostPromise.Worlds ps) p q := by
  apply pair.upToStop_of_above initial 3
  intro w _ d k
  dsimp only
  rw [h.above w d k]
  exact ⟨fun _ => Iff.rfl, fun _ _ _ _ => Iff.rfl, fun _ _ _ => Iff.rfl⟩

end MixedSeedPivot
end EsmSplit.Approaches.Operations
end

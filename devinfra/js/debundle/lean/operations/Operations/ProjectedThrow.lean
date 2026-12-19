module

public import Operations.MachineSchedule
public import Operations.MachineSegments
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.SuspendingEquivalence
public import EsmSplit.CoreJS.CheckpointRoots

public section

namespace EsmSplit.Approaches.Operations.PrivateThrow
open CoreJS CoreJS.LinkedBehavior

/-- The frame is indexed by the two exit states and the value they throw.
In particular its queued roots are those of these states. -/
inductive ExitFrame (v : Val) (s t : State w) : Prop where
  | intro (A : HeapNode → Prop) (frame : VisibleFrame A s t) (value : SafeVal A v)

inductive Rows (s : State w) : List LinkedUnit → List LinkedUnit → Prop where
  | swap {i j : Nat} {arg rhs : Expr} {name : Name} {v x : Val} {reader writer : Env}
      {c : Addr} {vs : List LinkedUnit}
      (thrown : arg.literalValue? = some v) (written : rhs.literalValue? = some x)
      (bound : writer.vars.lookup name = some c) (fresh : s.cellAt c = some ⟨none,false⟩)
      (frame : ExitFrame v {s with region := i+1} {s.assign c x with region := i+1})
      (target : MachineExchange.Ordered [(j,.decl .const name rhs,writer),(i,.throw arg,reader)] vs) :
      Rows s [(i,.throw arg,reader),(j,.decl .const name rhs,writer)] vs

structure Checked (pair : CheckedProbePair p q) : Prop where
  initial : pair.before.ready = pair.after.ready
  exports : SameExports p q
  rows : Rows pair.before.ready (unitsOf pair.before.linked) (unitsOf pair.after.linked)

/-- The two exits differ only by a write to the linked destination. General
reached states must supply their actual queued roots and callback errors. -/
def rows? (s : State w) (us vs : List LinkedUnit)
    (roots? : (allowed : HeapNode → Bool) → Option (PLift (CheckpointRoots (fun n => allowed n) s)) :=
      fun allowed => (CheckpointRoots.check allowed s).toOption) : Option (PLift (Rows s us vs)) :=
  match us with
  | [(i,.throw arg,reader),(j,.decl .const name rhs,writer)] => do
    let ⟨v,thrown⟩ ← arg.literalValue?.attach
    let ⟨x,written⟩ ← rhs.literalValue?.attach
    let ⟨c,bound⟩ ← (writer.vars.lookup name).attach
    if fresh : s.cellAt c = some ⟨none,false⟩ then
      let left := {s with region := i+1}
      let frame? (allowed : HeapNode → Bool) : Option (PLift (ExitFrame v left (left.assign c x))) := do
        guard (allowed (.obj globalObject) && (s.objAt globalObject).isSome)
        let .isFalse away := (inferInstance : Decidable (allowed (.cell c) = true)) | none
        let .isTrue safe := (inferInstance : Decidable (v.nodes.all allowed = true)) | none
        let ⟨roots⟩ ← roots? allowed
        let .isTrue closed := (inferInstance : Decidable (accessOk s [] allowed = true)) | none
        have pending : CheckpointRoots (fun n => allowed n) left := ⟨roots.queued, roots.errors⟩
        return ⟨_, pending.visible ((accessOk_sound closed).withRegion (i+1)) away x,
          List.all_eq_true.mp safe⟩
      let ⟨frame⟩ ← frame? (fun n => n.addr.region == globalObject.region) <|> frame? (fun n => n != .cell c)
      let ⟨target⟩ ← (MachineExchange.checkOrdered
        [(j,.decl .const name rhs,writer),(i,.throw arg,reader)] vs).toOption
      return ⟨.swap thrown written bound fresh frame target⟩
    else none
  | _ => none

/-- Construct the witness at the two installed schedules. Reuse the ready
and export proofs from linking. No exchange script or run is inspected. -/
def atLinks? (work : MachineFamily.Prepared p q) (initial : work.pair.before.ready = work.pair.after.ready)
    (exports : SameExports p q) : Option (PLift (Checked work.pair)) := do
  have entry := (Res.ok.inj (work.pair.before.equation.symm.trans
    (link_from_probe work.pair.before World.probe []))).2
  let ⟨rows⟩ ← rows? work.pair.before.ready work.rows.before.full work.rows.after.full
    (fun _ => some ⟨by rw [entry]; constructor <;> simp [linkState]⟩)
  return ⟨initial, exports, work.rows.before.all_eq.symm ▸ work.rows.after.all_eq.symm ▸ rows⟩

open CoreJS.LinkedBehavior.JobObservation

/-- Evidence refers to the exact returned states, including pending work. -/
structure Paired (a b : Res w Unit) : Prop where
  observed : ∃ v s t, a = .throw v s ∧ b = .throw v t ∧ snapshot s v = snapshot t v

theorem ExitFrame.paired (frame : ExitFrame v s t) : Paired (.throw v s) (.throw v t) := by
  obtain ⟨_, h, hv⟩ := frame
  exact ⟨v, s, t, rfl, rfl, h.snapshot_eq hv⟩

/-- Only the fresh linked entry uses the new world's initial host state.
The two pure rows preserve the entry queue and callback errors on either path. -/
private theorem Rows.atEntry {s : State World.probe} (rows : Rows s us vs) (w : World) (d : Display) :
    Rows (linkState w d s) us vs := by
  cases rows with
  | swap thrown written bound fresh frame target =>
    obtain ⟨A, h, hv⟩ := frame
    refine .swap thrown written bound fresh ?_ target
    refine ⟨A, ⟨rfl, rfl, rfl, rfl, h.handed, ?_, ?_, ?_, h.objs, h.cells⟩, hv⟩
    · simp [linkState]
    · simp [linkState]
    · intro a b ha edge
      apply h.closed a b ha
      cases edge with
      | obj found mem => exact .obj found mem
      | cell found mem => exact .cell found mem

private theorem machineStop {arg : Expr} (hit : arg.literalValue? = some v)
    (t : State w) (i k : Nat) (reader : Env) :
    inRegion i (Machine.execStmt (k+4) reader (.throw arg)) t = .throw v {t with region := i+1} := by
  have stop : Machine.execStmt (k+4) reader (.throw arg) {t with region := i+1} =
      .throw v {t with region := i+1} := by
    change ((Machine.run (k+3) (.expr reader arg, [.throwStmt]) >>= Machine.Ret.flow?) _) = _
    rw [Machine.literalStep hit]
    rfl
  rw [inRegion_result, stop]

/-- The same row certificate applies under pending jobs. No entry-world
transport or empty-queue premise is involved in this machine result. -/
theorem Rows.machineFrom {s : State w} (h : Rows s us vs) (k : Nat) :
    Paired (Machine.runUnits (k+4) us s) (Machine.runUnits (k+4) vs s) := by
  cases h with
  | @swap i j arg rhs name v x reader writer c vs thrown written bound _ frame target =>
    rw [← target.runs w (k+2)]
    have write := SharedPrefix.literalWrite (s := s) (id := j) (kind := .const)
      (by decide) bound written (k+2)
    rw [ite_eq_right (by omega)] at write
    simp only [Machine.runUnits, M.bind_apply, machineStop thrown, write]
    exact frame.paired

theorem Rows.machine (h : Rows s us vs) (w : World) (d : Display) (k : Nat) :
    Paired (Machine.runUnits (k+4) us (linkState w d s)) (Machine.runUnits (k+4) vs (linkState w d s)) :=
  (h.atEntry w d).machineFrom k

/-- Three ticks suffice to reach the throw frame or the declaration
frame, but neither row can terminate before its fourth tick. Monotonicity
covers the shorter budgets even if the target has different linked scopes. -/
private theorem Rows.short {s : State w} (h : Rows s us vs) {n : Nat} (short : n ≤ 3) :
    Machine.runUnits n us s = .fuel ∧ Machine.runUnits n vs s = .fuel := by
  have lower (xs : List LinkedUnit) (hit : Machine.runUnits 3 xs s = .fuel) :
      Machine.runUnits n xs s = .fuel :=
    (Machine.Suspending.runUnits_le short xs s).elim id (·.trans hit)
  cases h with
  | @swap i j arg rhs name v x reader writer c vs thrown written bound _ frame target =>
    apply And.intro <;> apply lower
    · have step : Machine.execStmt 3 reader (.throw arg) {s with region := i+1} = .fuel := by
        change ((Machine.run (1+1) (.expr reader arg, [.throwStmt]) >>= Machine.Ret.flow?) _) = _
        rw [Machine.literalStep thrown]
        rfl
      simp only [Machine.runUnits, M.bind_apply, inRegion_result, step]
    · rw [← target.runs w 1]
      have write := SharedPrefix.literalWrite (s := s) (id := j) (kind := .const)
        (by decide) bound written 1
      simp only [Machine.runUnits, M.bind_apply, write]
      rfl

theorem Checked.endingsAt {pair : CheckedProbePair p q} (h : Checked pair)
    (w : World) (d : Display) (n : Nat) :
    Machine.Suspending.EndingsAt (Machine.runProgram w d n p) (Machine.runProgram w d n q) := by
  apply Machine.Suspending.EndingsAt.of_units (pair.before.forWorld w d) (pair.after.forWorld w d)
  change Machine.Suspending.EndingsAt (Machine.runUnits n (unitsOf pair.before.linked) (linkState w d pair.before.ready))
    (Machine.runUnits n (unitsOf pair.after.linked) (linkState w d pair.after.ready))
  rw [← h.initial]
  by_cases short : n ≤ 3
  · obtain ⟨a, b⟩ := ((h.rows.atEntry w d).short short)
    rw [a, b]
    exact .refl _
  · obtain ⟨k, rfl⟩ : ∃ k, n = k+4 := ⟨n-4, by omega⟩
    obtain ⟨_, _, _, a, b, same⟩ := h.rows.machine w d k
    rw [a, b]
    exact .thrown same

/-- The preview keeps entry export identity alongside both normal and
user-throw observations in every admitted world. -/
theorem Checked.endings {pair : CheckedProbePair p q} (h : Checked pair) (ps : List HostPromise) :
    SameExports p q ∧ Machine.Suspending.Equivalent .endings (HostPromise.Worlds ps) p q :=
  ⟨h.exports, Machine.Suspending.Equivalent.of_endingsAt fun w _ d n => h.endingsAt w d n⟩

end EsmSplit.Approaches.Operations.PrivateThrow
end

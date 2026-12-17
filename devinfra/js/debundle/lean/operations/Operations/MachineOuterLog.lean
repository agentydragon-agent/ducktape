module

public import Operations.MachineOuterPrefix
public import Operations.MachineOuterRequests

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineOuter

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {w : World} {p q : Program} {d : Display} {dispatch : Nat → Call w} {fuel : Nat}
  {l : CheckedLink p w d} {s t : State w} {log : List (Pending × State w)}

/-- Stop at a row boundary, without inspecting the suffix. Record calls
only after their saved frames finish. Each request retains the entire
continuation, including the rows beyond the requested cut. -/
def collect (dispatch : Nat → Call w) (fuel : Nat) :
    Nat → List LinkedUnit → State w → Option (List (Pending × State w) × State w)
  | 0, _, s => some ([], s)
  | _+1, [], _ => none
  | n+1, (id, stmt, env) :: rest, s =>
    let split := inspectStmt fuel env stmt {s with region := id + 1}
    match split.run dispatch with
    | .ok _ next => (collect dispatch fuel n rest {next with region := 0}).map fun (later, final) =>
        (split.record id rest ++ later, final)
    | _ => none

/-- A log exists exactly when the requested rows complete. This includes
ordinary rows and the binding step after each returning handler. -/
theorem collect_iff (pre rest : List LinkedUnit) :
    (∃ entries, collect dispatch fuel pre.length (pre ++ rest) s = some (entries, t)) ↔
      run dispatch fuel pre s = .ok () t := by
  induction pre generalizing s with
  | nil => simp [collect, run, show (pure () : M w Unit) s = .ok () s from rfl]
  | cons row pre ih =>
    obtain ⟨id, stmt, env⟩ := row
    rw [List.length_cons, List.cons_append, collect, run, M.bind_apply, inRegion_result]
    unfold exec
    cases step : (inspectStmt fuel env stmt {s with region := id + 1}).run dispatch with
    | ok flow next =>
      rw [← ih (s := {next with region := 0})]
      cases tail : collect dispatch fuel pre.length (pre ++ rest) {next with region := 0} with
      | some pair => cases pair; simp [tail]
      | none => simp [tail]
    | _ => simp

private def Resumed (dispatch : Nat → Call w) (a : Pending) (u : State w) : Prop :=
  ∃ flow next, a.site.resume a.spare (dispatch a.spare a.site.callee .undef a.site.args) u =
    .ok flow next

private theorem collect_split {n : Nat} {rows : List LinkedUnit}
    (seen : collect dispatch fuel n rows s = some (log, t)) :
    n ≤ rows.length ∧ requestsFrom dispatch fuel rows s =
      log ++ requestsFrom dispatch fuel (rows.drop n) t ∧
    ∀ a u, (a, u) ∈ log → Resumed dispatch a u := by
  induction n generalizing rows s log with
  | zero =>
    simp only [collect, Option.some.injEq, Prod.mk.injEq] at seen
    obtain ⟨rfl, rfl⟩ := seen
    simp
  | succ n ih =>
    cases rows with
    | nil => contradiction
    | cons row rows =>
      obtain ⟨id, stmt, env⟩ := row
      rw [collect] at seen
      cases step : (inspectStmt fuel env stmt {s with region := id + 1}).run dispatch <;>
        rw [step] at seen <;> try contradiction
      next flow next =>
        cases tail : collect dispatch fuel n rows {next with region := 0} with
        | none => simp [tail] at seen
        | some pair =>
          obtain ⟨later, final⟩ := pair
          simp only [tail, Option.map_some, Option.some.injEq, Prod.mk.injEq] at seen
          obtain ⟨rfl, rfl⟩ := seen
          obtain ⟨bound, split, resumed⟩ := ih tail
          refine ⟨Nat.succ_le_succ bound, ?_, ?_⟩
          · simp only [requestsFrom, step, List.drop_succ_cons, split, List.append_assoc]
          intro a u member
          rcases List.mem_append.mp member with first | later
          · cases found : inspectStmt fuel env stmt {s with region := id + 1} <;>
              simp [found, Split.record] at first
            obtain ⟨rfl, rfl⟩ := first
            rw [found] at step
            exact ⟨flow, next, step⟩
          · exact resumed _ _ later

/-- The cut keeps the exact order and multiplicity of successful requests.
The next request can still throw or stop and belongs only to the suffix. -/
theorem collect_observe {n : Nat} (enough : 2 ≤ fuel)
    (seen : collect dispatch fuel n (executableUnits l) l.ready = some (log, t)) :
    let rest := (executableUnits l).drop n
    Prefix dispatch fuel l rest t ∧
    requests dispatch fuel l = log ++ requestsFrom dispatch fuel rest t ∧
    ∀ a u, (a, u) ∈ log → Hit dispatch fuel l a u ∧
      ∃ flow next, a.site.resume a.spare (dispatch a.spare a.site.callee .undef a.site.args) u =
          .ok flow next ∧ Prefix dispatch fuel l a.rest {next with region := 0} := by
  intro rest
  obtain ⟨bound, split, resumed⟩ := collect_split seen
  have trace : requests dispatch fuel l = log ++ requestsFrom dispatch fuel rest t := by
    rw [requests, ite_eq_right (by omega)]
    exact split
  refine ⟨⟨enough, (executableUnits l).take n, (List.take_append_drop n _).symm, ?_⟩, trace, ?_⟩
  · apply (collect_iff _ rest).mp
    exact ⟨log, by simpa only [rest, List.length_take, Nat.min_eq_left bound, List.take_append_drop] using seen⟩
  · intro a u member
    have hit := (mem_requests dispatch fuel l).mp (trace.symm ▸ List.mem_append_left _ member)
    obtain ⟨flow, next, ran⟩ := resumed _ _ member
    exact ⟨hit, flow, next, ran, hit.resume ran⟩

theorem collect_ordered (links : OrderedLinks p q) (r : CheckedLink q w d) (n : Nat) :
    collect dispatch fuel n (executableUnits l) l.ready =
      collect dispatch fuel n (executableUnits r) r.ready := by
  obtain ⟨rows, state⟩ := aligned links l r
  rw [rows, state]

/-- Both the cut and each recorded dispatch recover the production run.
Only a normal return drains the FIFO. A throw retains pending jobs. -/
theorem collect_machine {n : Nat} (enough : 2 ≤ fuel)
    (seen : collect Machine.call fuel n (executableUnits l) l.ready = some (log, t))
    (scope : OrderedMachine.compatible (executableUnits l) (OrderedMachine.active l) = true) :
    let observed := fun result => beforeJobs w d fuel p = result ∧
      Machine.runProgram w d fuel p = MachineSites.checkpoint fuel result
    observed (Machine.runUnits fuel ((executableUnits l).drop n) t) ∧
    ∀ a u, (a, u) ∈ log → observed (a.invoke Machine.call fuel u) := by
  intro observed
  have recover (result) (ran : schedule Machine.call fuel l = result) : observed result := by
    have before : beforeJobs w d fuel p = result := by
      rw [beforeJobs, M.bind_apply, l.equation]
      exact (schedule_machine l fuel l.ready_root scope).symm.trans ran
    exact ⟨before, by rw [MachineCheckpoint.finish, before]; rfl⟩
  obtain ⟨cursor, _, logged⟩ := collect_observe enough seen
  exact ⟨recover _ (by rw [cursor.factor, run_machine]),
    fun a u member => recover _ (logged a u member).1.factor⟩

end EsmSplit.Approaches.Operations.MachineOuter

end

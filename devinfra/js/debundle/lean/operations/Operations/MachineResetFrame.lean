module

public import EsmSplit.CoreJS.MachineRunFrame
public import Operations.MachineScopeCheck

public section

namespace EsmSplit.Approaches.Operations.MachineResetFrame

open CoreJS CoreJS.Machine

variable {w : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop} {A : HeapNode → Prop}
  {n : Nat} {s t : State w} {units : List LinkedUnit}

/-- The module environment may contain the protected binding. Run the
statement in its actual scope using agreement with its free-name capture.
The scope proof includes the declaration target, receiver and home object. -/
private theorem statement (frame : RunFrame w G r R A n) {env : Env} {stmt : Stmt}
    (scope : MachineScope.supported stmt) (safe : Env.Safe A (env.capture stmt.free)) :
    ReachFrame G r R [] A (Ret.Safe A) (Machine.run n (.stmt env stmt, []) : M w Ret) := by
  obtain ⟨⟨agree⟩, _⟩ := Option.isSome_iff_exists.mp
    (show (MachineScope.checkStmt stmt).isSome = true from scope)
  rw [← agree (Agree.capture env stmt.free) (k := []) ⟨fun _ _ => rfl, fun _ _ => rfl⟩ n]
  exact frame _ ⟨safe, by simp⟩

/-- A successful prefix preserves the protected heap row and bindings,
including initialization and mutability. Carry heap closure to the next unit so calls
can allocate, mutate accessible state and hand objects to the host. -/
theorem runUnits_ok (frame : RunFrame w G r R A n)
    (scope : units.all fun u => MachineScope.supported u.stmt)
    (roots : ∀ u ∈ units, Runs G r (u.id + 1) ∧ Env.Safe A (u.env.capture u.stmt.free))
    (access : Access [] A s) (root : s.region = 0) (normal : Machine.runUnits n units s = .ok () t) :
    Access [] A t ∧ t.region = 0 ∧ t.heap[r]? = s.heap[r]? ∧
      ∀ c : Addr, c.region = r ∨ R c → t.cellAt c = s.cellAt c := by
  induction units generalizing s with
  | nil => cases normal; exact ⟨access, root, rfl, fun _ _ => rfl⟩
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    obtain ⟨head, tail⟩ := List.forall_mem_cons.mp roots
    simp only [List.all_cons, Bool.and_eq_true] at scope
    obtain ⟨_, _, first, rest⟩ := bind_ok normal
    obtain ⟨z, done, rfl⟩ := inRegion_ok_state first
    obtain ⟨result, mid, ran, finish⟩ := bind_ok done
    have eq : mid = z := by cases result <;> cases finish <;> rfl
    subst mid
    have step := statement frame scope.1 head.2
    have active := access.withRegion (id+1)
    have kept := step.preserves _ active head.1
    have closed := step.accessible _ active head.1
    rw [ran] at kept closed
    obtain ⟨after, zero, heap, same⟩ := ih scope.2 tail (closed.2.withRegion 0) rfl rest
    refine ⟨after, zero, heap.trans kept.heap, fun c hc => (same c hc).trans ?_⟩
    rcases hc with privateRegion | read
    · simp only [State.cellAt, privateRegion, kept.cells]
    · exact kept.reads c read

/-- The normal-exit obligation for exchanging a redundant
[VariableStatement](https://tc39.es/ecma262/#sec-variable-statement)
with a block of calls. A throw skips the delayed write. The initial
binding and the short-fuel check are separate obligations. -/
theorem keepReset {c : Addr} (frames : ∀ n, RunFrame w G c.region R A n)
    (scope : units.all fun u => MachineScope.supported u.stmt)
    (roots : ∀ u ∈ units, Runs G c.region (u.id + 1) ∧ Env.Safe A (u.env.capture u.stmt.free))
    (access : Access [] A s) (before : s.region = 0 ∧ s.cellAt c = some ⟨some .undef, true⟩) :
    ∀ n t, Machine.runUnits n units s = .ok () t →
      t.region = 0 ∧ t.cellAt c = some ⟨some .undef, true⟩ := by
  intro n t normal
  obtain ⟨_, root, _, same⟩ := runUnits_ok (frames n) scope roots access before.1 normal
  exact ⟨root, (same c (.inl rfl)).trans before.2⟩

/-- Check the roots once at link time. For any successful prefix, recover
both the initial reset condition at the reached state and its preservation
across the calls, even at a different fuel bound. -/
theorem afterPrefix {c : Addr} {pre : List LinkedUnit} (frames : ∀ n, RunFrame w G c.region R A n)
    (scope : (pre ++ units).all fun u => MachineScope.supported u.stmt)
    (roots : ∀ u ∈ pre ++ units, Runs G c.region (u.id + 1) ∧ Env.Safe A (u.env.capture u.stmt.free))
    (access : Access [] A s) (initial : s.region = 0 ∧ s.cellAt c = some ⟨some .undef, true⟩)
    (reached : Machine.runUnits n pre s = .ok () t) :
    (t.region = 0 ∧ t.cellAt c = some ⟨some .undef, true⟩) ∧
      ∀ m u, Machine.runUnits m units t = .ok () u →
        u.region = 0 ∧ u.cellAt c = some ⟨some .undef, true⟩ := by
  simp only [List.all_append, Bool.and_eq_true] at scope
  obtain ⟨closed, root, _, same⟩ := runUnits_ok (frames n) scope.1
    (fun u hu => roots u (List.mem_append_left _ hu)) access initial.1 reached
  have before := And.intro root ((same c (.inl rfl)).trans initial.2)
  exact ⟨before, keepReset frames scope.2 (fun u hu => roots u (List.mem_append_right _ hu)) closed before⟩

end EsmSplit.Approaches.Operations.MachineResetFrame

end

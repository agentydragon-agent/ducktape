module

public import Operations.ScalarFrames

@[expose] public section

namespace EsmSplit.Approaches.Operations.LiteralProducer

open CoreJS ScalarFrames

variable {ι : Type} {row : ι → LinkedUnit} {ids : List ι} {producer : ι}

/-- Normal segments of the current prefix which omit the producer preserve its cell.
The caller can derive this from single-row frames; no assumption about other schedules. -/
def Framed (row : ι → LinkedUnit) (ids : List ι) (producer : ι) (cell : Addr)
    (run : List LinkedUnit → M w Unit) : Prop :=
  ∀ (xs : List ι), (∀ i ∈ xs, i ∈ ids ∧ i ≠ producer) → ∀ s t,
    run (xs.map row) s = .ok () t → t.cellAt cell = s.cellAt cell

/-- Split the actual normally completed prefix at its unique producer. Assignment
updates the original binding's value and preserves mutability; it creates no
binding at an absent address. This does not assume that the seed was live. -/
private theorem through (x : Write (row producer)) (mem : producer ∈ ids) (once : ids.Nodup)
    (run : List LinkedUnit → M w Unit)
    (append : ∀ xs ys, run (xs ++ ys) = (run xs >>= fun _ => run ys))
    (step : ∀ s t, run [row producer] s = .ok () t →
      t.cellAt x.cell = (s.cellAt x.cell).map (fun b => {b with value := some x.value}))
    (frame : Framed row ids producer x.cell run) {s t : State w}
    (hit : run (ids.map row) s = .ok () t) :
    t.cellAt x.cell = (s.cellAt x.cell).map (fun b => {b with value := some x.value}) := by
  obtain ⟨pre, post, rfl⟩ := List.append_of_mem mem
  obtain ⟨_, right, disjoint⟩ := List.nodup_append.mp once
  have leftSafe : ∀ i ∈ pre, i ∈ pre ++ producer :: post ∧ i ≠ producer := by
    intro i hi
    exact ⟨List.mem_append_left _ hi, fun eq => disjoint _ hi _ List.mem_cons_self eq⟩
  have rightSafe : ∀ i ∈ post, i ∈ pre ++ producer :: post ∧ i ≠ producer := by
    intro i hi
    exact ⟨List.mem_append_right _ (List.mem_cons_of_mem _ hi),
      fun eq => (List.nodup_cons.mp right).1 (eq ▸ hi)⟩
  rw [List.map_append, List.map_cons, append] at hit
  obtain ⟨_, before, first, rest⟩ := bind_ok hit
  change run ([row producer] ++ post.map row) before = _ at rest
  rw [append] at rest
  obtain ⟨_, after, wrote, last⟩ := bind_ok rest
  rw [frame post rightSafe _ _ last, step _ _ wrote, frame pre leftSafe _ _ first]

private theorem assigned (x : Write u) {n cost : Nat} {s t : State w}
    (normal : (if n < cost then Res.fuel else
      Res.ok () {s.assign x.cell x.value with region := 0}) = .ok () t) :
    t.cellAt x.cell = (s.cellAt x.cell).map (fun b => {b with value := some x.value}) := by
  split at normal
  · contradiction
  cases normal
  exact s.cellAt_assign_self x.cell x.value

theorem evaluator (x : Write (row producer)) (mem : producer ∈ ids) (once : ids.Nodup)
    (frame : Framed row ids producer x.cell (runUnits (W := w) n)) {s t : State w}
    (hit : runUnits n (ids.map row) s = .ok () t) :
    t.cellAt x.cell = (s.cellAt x.cell).map (fun b => {b with value := some x.value}) :=
  through x mem once (runUnits n) (OrderedRows.append _ (execStmt n) (fun _ _ => rfl) rfl)
    (fun s _ h => assigned x ((x.evalStep w n s).symm.trans h)) frame hit

theorem machine (x : Write (row producer)) (mem : producer ∈ ids) (once : ids.Nodup)
    (frame : Framed row ids producer x.cell (Machine.runUnits (W := w) n)) {s t : State w}
    (hit : Machine.runUnits n (ids.map row) s = .ok () t) :
    t.cellAt x.cell = (s.cellAt x.cell).map (fun b => {b with value := some x.value}) :=
  through x mem once (Machine.runUnits n) (OrderedRows.append _ (Machine.execStmt n) (fun _ _ => rfl) rfl)
    (fun s _ h => assigned x ((x.machineStep w n s).symm.trans h)) frame hit

end EsmSplit.Approaches.Operations.LiteralProducer

end

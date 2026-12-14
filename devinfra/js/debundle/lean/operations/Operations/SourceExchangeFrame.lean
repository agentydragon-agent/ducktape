module

public import Operations.RecursiveCallerFrame
public import Operations.SourceReplayWorld
public import EsmSplit.CoreJS.LinkedPivotCheck

public section

namespace EsmSplit.Approaches.Operations.SourceExchangeFrame

open CoreJS CoreJS.LinkedBehavior LiveClosureSource RecursiveSource

variable {W : World} {p : CallableReceiver.Plan} {tree : ModuleFiles.Readback}

private def restrictUnit (u : LinkedUnit) : LinkedUnit :=
  (u.id, u.stmt, u.env.capture u.stmt.free)

/-- A module scope can contain the protected cell even when neither
statement uses it. Include declaration targets as well as reads. -/
private theorem sameCaptures (block : List LinkedUnit) :
    SameUnits (block.map restrictUnit) block := by
  induction block with
  | nil => exact .nil
  | cons u us ih =>
    refine .cons ⟨rfl, rfl, rfl, rfl, fun x hx => ?_⟩ ih
    change x ∈ u.stmt.free at hx
    change (u.env.capture u.stmt.free).vars.lookup x = u.env.vars.lookup x
    simp only [Env.capture, lookup_filterMap, List.mem_eraseDups, hx, ite_true]

/-- Prove the frame with just the free bindings, then transfer it to
the full linked scopes. Heap edges and handed roots are checked in the
actual state, not a projection of that state. -/
theorem outside_frame (view : View p tree) (fuel : Nat) (block : List LinkedUnit)
    (s : State W) {r : Nat} (nonzero : r ≠ 0)
    (scope : ∀ u ∈ block, IsolatedUnit r u) (access : Access [] (Outside r) s) :
    BlockFrame r (fun _ => False) [] (Outside r) (units (call (some view)) fuel block) s := by
  rw [← SourceReplayWorld.units_same _ fuel (sameCaptures block)]
  apply units_frame (G := fun _ => True) (unprotected_away _ _)
    (fun _ h => ⟨h.1, h.1, fun h => h⟩) (fun _ => Ne.symm nonzero) _ _ _ _ s access
  intro v hv
  obtain ⟨u, hu, rfl⟩ := List.mem_map.mp hv
  exact ⟨⟨(scope u hu).1, trivial⟩, (scope u hu).2⟩

def check (view : View p tree) (fuel : Nat) (block : List LinkedUnit)
    (s : State W) (r : Nat) :
    Except String (PLift (BlockFrame r (fun _ => False) [] (Outside r)
      (units (call (some view)) fuel block) s)) := do
  let .isTrue hz := (inferInstance : Decidable (r ≠ 0)) | throw "cannot protect the intrinsic region"
  if block.any (fun u => u.id + 1 == r) then throw "protected region runs in the block"
  if ok : (block.map PreparedUnit.ofUnit).all (unitEnvOk r) = true then
    have scope : ∀ u ∈ block, IsolatedUnit r u := by
      simpa [List.map_map, Function.comp_def, PreparedUnit.ofUnit] using isolatedUnits_of_check ok
    if ha : accessOk s [] (outsideRegion r) = true then
      return ⟨outside_frame view fuel block s hz scope (accessOk_outsideRegion ha)⟩
    else throw "protected region reachable from the entry heap"
  else throw "protected region in a statement capture"

theorem keeps_cell {s t : State W} {m : M W Unit} {a : Addr}
    (frame : BlockFrame a.region (fun _ => False) [] (Outside a.region) m s)
    (ran : m s = .ok () t) : t.cellAt a = s.cellAt a := by
  have kept := frame.retains
  rw [ran] at kept
  unfold State.cellAt
  rw [kept.bindings]

/-- A source string already stored at block entry stays in that exact
binding. The resulting heap still satisfies the same reachability bound. -/
theorem keeps_source {s t : State W} {m : M W Unit} {a : Addr} {text : String}
    (frame : BlockFrame a.region (fun _ => False) [] (Outside a.region) m s)
    (stored : (s.cellAt a).bind Binding.value = some (.str text))
    (ran : m s = .ok () t) :
    t.cellAt a = s.cellAt a ∧ (t.cellAt a).bind Binding.value = some (.str text) ∧
      Access [] (Outside a.region) t := by
  have kept := keeps_cell (a := a) frame ran
  have access := frame.accessible
  rw [ran] at access
  exact ⟨kept, by rw [kept, stored], access.2⟩

end EsmSplit.Approaches.Operations.SourceExchangeFrame

end

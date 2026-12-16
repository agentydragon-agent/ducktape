module

public import EsmSplit.CoreJS.HostObservation
public import EsmSplit.CoreJS.SuspendingFuel

@[expose] public section

/-!
# Host observations of a completed machine run

Use the production runner, including its job drain. The projections below
retain the synchronous observation boundary: a user throw has an empty
queue, and `Res.StopsWith` can omit pending work at a model stop. Compare
the full result or a job snapshot when queued work matters.
-/

namespace CoreJS.Machine

export Suspending (Ends)

/-- A user throw with no pending work and the specified host-visible heap. -/
def ThrowsWith (w : World) (display : Display) (P : Program) (v : Val) (out : Array String) (world : Host w)
    (view : HeapNode → Option (Obj ⊕ Binding)) : Prop :=
  ∃ r, Ends w display P r ∧ LinkedBehavior.JobObservation.Observes r (.user v)
    ⟨out, world, view, #[], fun _ => none⟩

/-- The host-visible effects of a model stop or uncaught engine error. -/
def StopsWith (w : World) (display : Display) (P : Program) (out : Array String) (world : Host w)
    (view : HeapNode → Option (Obj ⊕ Binding)) : Prop :=
  ∃ r, Ends w display P r ∧ r.StopsWith out world view

/-- Equal normal machine endings. -/
def NormalEquivalent (worlds : World → Prop) (source candidate : Program) : Prop :=
  ∀ w, worlds w → ∀ display (final : State w),
    Ends w display source (.ok () final) ↔ Ends w display candidate (.ok () final)

/-- Equal uncaught user throws as observed by the host. -/
def ThrowEquivalent (worlds : World → Prop) (source candidate : Program) : Prop :=
  ∀ w, worlds w → ∀ display v out (world : Host w) view,
    ThrowsWith w display source v out world view ↔ ThrowsWith w display candidate v out world view

/-- Equal stops as observed by the host. -/
def StopEquivalent (worlds : World → Prop) (source candidate : Program) : Prop :=
  ∀ w, worlds w → ∀ display out (world : Host w) view,
    StopsWith w display source out world view ↔ StopsWith w display candidate out world view

/-- Equal machine endings, including the complete state at any abrupt exit. -/
def SameEndings (worlds : World → Prop) (source candidate : Program) : Prop :=
  ∀ w, worlds w → ∀ display (r : Res w Unit), Ends w display source r ↔ Ends w display candidate r

/-- Project full machine results onto the three observations. No correspondence
between machine step bounds and evaluator depth bounds is required. -/
theorem SameEndings.observations {worlds : World → Prop} {p q : Program} (same : SameEndings worlds p q) :
    NormalEquivalent worlds p q ∧ ThrowEquivalent worlds p q ∧ StopEquivalent worlds p q := by
  refine ⟨fun w hw d s => same w hw d (.ok () s), ?_, ?_⟩
  · intro w hw d v out host view
    exact exists_congr fun r => and_congr (same w hw d r) Iff.rfl
  · intro w hw d out host view
    exact exists_congr fun r => and_congr (same w hw d r) Iff.rfl

end CoreJS.Machine

end

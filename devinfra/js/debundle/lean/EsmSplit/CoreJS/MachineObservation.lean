module

public import EsmSplit.CoreJS.HostObservation
public import EsmSplit.CoreJS.Machine

@[expose] public section

/-!
# CoreJS: what a machine run exposes to its host

These predicates describe the machine's endings and host-visible effects
without depending on the evaluator or on a proof that the two agree. The
transfer from evaluator certificates lives in `MachineObservationBridge`.
-/

namespace CoreJS.Machine

open CoreJS

/-- The program ends with `r` on the machine: some bound on the steps is enough. -/
def Ends (W : World) (display : Display) (P : Program) (r : Res W Unit) : Prop :=
  ∃ n, Machine.runProgram false W display n P = r ∧ r ≠ .fuel

/-- A user throw on the machine, with the same host-visible effects as the evaluator relation. -/
def ThrowsWith (w : World) (display : Display) (P : Program) (v : Val) (out : Array String) (world : Host w)
    (view : HeapNode → Option (Obj ⊕ Binding)) : Prop :=
  ∃ n, LinkedBehavior.JobObservation.Observes (Machine.runProgram false w display n P) (.user v)
    ⟨out, world, view, #[], fun _ => none⟩

/-- A stop on the machine, using the shared unknown/engine-error observation. -/
def StopsWith (w : World) (display : Display) (P : Program) (out : Array String) (world : Host w)
    (view : HeapNode → Option (Obj ⊕ Binding)) : Prop :=
  ∃ n, (Machine.runProgram false w display n P).StopsWith out world view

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

/-- Equal machine endings, with their complete final states. -/
def SameEndings (worlds : World → Prop) (source candidate : Program) : Prop :=
  ∀ w, worlds w → ∀ display (r : Res w Unit), Ends w display source r ↔ Ends w display candidate r

end CoreJS.Machine

end

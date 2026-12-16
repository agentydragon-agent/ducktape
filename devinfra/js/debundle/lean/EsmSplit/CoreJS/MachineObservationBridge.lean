module

public import EsmSplit.CoreJS.MachineComplete
public import EsmSplit.CoreJS.MachineObservation
public import EsmSplit.CoreJS.ThrowEquivalent

@[expose] public section

/-! Transfer the evaluator's existing certificates to the Eval-free machine observation predicates. -/

namespace CoreJS.Machine

open CoreJS CoreJS.LinkedBehavior

/-- An observation of a result that is not out of fuel holds of some evaluator run exactly when it holds of some
machine run. -/
theorem exists_run_iff {W : World} {display : Display} {P : Program} (Q : Res W Unit → Prop)
    (hQ : ∀ r, Q r → r ≠ .fuel) :
    (∃ k, Q (CoreJS.runProgram W display k P)) ↔ ∃ n, Q (Machine.runProgram false W display n P) := by
  constructor
  · rintro ⟨k, hk⟩
    obtain ⟨n, hn⟩ := (runProgram_agree W display P _ (hQ _ hk)).mp ⟨k, rfl⟩
    exact ⟨n, hn ▸ hk⟩
  · rintro ⟨n, hn⟩
    obtain ⟨k, hk⟩ := (runProgram_agree W display P _ (hQ _ hn)).mpr ⟨n, rfl⟩
    exact ⟨k, hk ▸ hn⟩

/-- The evaluator and machine define the same finite normal endings. -/
theorem ends_iff {W : World} {display : Display} {P : Program} {r : Res W Unit} :
    CoreJS.Ends W display P r ↔ Ends W display P r :=
  exists_run_iff (fun r' => r' = r ∧ r ≠ .fuel) fun _ ⟨e, h⟩ => e ▸ h

theorem throwsWith_iff {w : World} {display : Display} {P : Program} {v : Val} {out : Array String}
    {world : Host w} {view : HeapNode → Option (Obj ⊕ Binding)} :
    LinkedBehavior.ThrowsWith w display P v out world view ↔ ThrowsWith w display P v out world view :=
  exists_run_iff
    (fun r => LinkedBehavior.JobObservation.Observes r (.user v) ⟨out, world, view, #[], fun _ => none⟩)
    (fun r seen => by cases r <;> simp [LinkedBehavior.JobObservation.Observes] at seen ⊢)

theorem stopsWith_iff {w : World} {display : Display} {P : Program} {out : Array String} {world : Host w}
    {view : HeapNode → Option (Obj ⊕ Binding)} :
    LinkedBehavior.StopsWith w display P out world view ↔ StopsWith w display P out world view :=
  exists_run_iff (fun r => r.StopsWith out world view) fun _ h => by
    rcases h with ⟨_, _, e, _⟩ | ⟨_, _, _, e, _⟩ <;> exact e ▸ fun h => by cases h

/-- What each `Strength` promises, on the machine. -/
def _root_.CoreJS.LinkedBehavior.Strength.HoldsOnMachine : Strength → (World → Prop) → Program → Program → Prop
  | .allOutcomes, worlds, a, b => SameEndings worlds a b
  | .upToStop, worlds, a, b =>
    (NormalEquivalent worlds a b ∧ ThrowEquivalent worlds a b) ∧ StopEquivalent worlds a b
  | .endings, worlds, a, b => NormalEquivalent worlds a b ∧ ThrowEquivalent worlds a b

theorem normalEquivalent {worlds : World → Prop} {a b : Program}
    (h : LinkedBehavior.NormalEquivalent worlds a b) : NormalEquivalent worlds a b :=
  fun w hw display final => ends_iff.symm.trans ((h w hw display final).trans ends_iff)

theorem throwEquivalent {worlds : World → Prop} {a b : Program} (h : LinkedBehavior.ThrowEquivalent worlds a b) :
    ThrowEquivalent worlds a b :=
  fun w hw display v out world view => throwsWith_iff.symm.trans ((h w hw display v out world view).trans throwsWith_iff)

theorem stopEquivalent {worlds : World → Prop} {a b : Program} (h : LinkedBehavior.StopEquivalent worlds a b) :
    StopEquivalent worlds a b :=
  fun w hw display out world view => stopsWith_iff.symm.trans ((h w hw display out world view).trans stopsWith_iff)

theorem sameEndings {worlds : World → Prop} {a b : Program}
    (h : LinkedBehavior.ScheduleEquivalent .allOutcomes worlds a b) : SameEndings worlds a b := by
  intro w hw display r
  refine ends_iff.symm.trans (Iff.trans ?_ ends_iff)
  simp only [CoreJS.Ends, h w hw display]

/-- **Every certificate holds on the machine.** -/
theorem _root_.CoreJS.LinkedBehavior.Strength.Holds.machine {s : Strength} {worlds : World → Prop} {a b : Program}
    (h : s.Holds worlds a b) : s.HoldsOnMachine worlds a b := by
  cases s
  · exact sameEndings h
  · exact ⟨⟨normalEquivalent h.1.1, throwEquivalent h.1.2⟩, stopEquivalent h.2⟩
  · exact ⟨normalEquivalent h.1, throwEquivalent h.2⟩

end CoreJS.Machine

end

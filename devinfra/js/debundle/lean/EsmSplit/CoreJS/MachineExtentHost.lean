module

public import EsmSplit.CoreJS.MachineExtent

@[expose] public section

namespace CoreJS.Machine.Extent

variable {W : World}

theorem toW (v : Val) : Extent (CoreJS.toW v : M W WVal) :=
  ofFrames fun r => frames_toW r _ v

theorem fromW (v : WVal) : Extent (CoreJS.fromW v : M W Val) :=
  ofFrames fun r => frames_fromW r _ v

theorem fromWorld (result : HostResult) : Extent (CoreJS.fromWorld result : M W Val) := by
  cases result <;> exact fun _ => ⟨rfl, rfl⟩

theorem mapM {α β : Type} {f : α → M W β} (each : ∀ x, Extent (f x)) (xs : List α) :
    Extent (xs.mapM f) := by
  induction xs with
  | nil => rw [List.mapM_nil]; exact pure _
  | cons x xs ih =>
    rw [List.mapM_cons]
    repeat' first | with_reducible exact each _ | with_reducible exact ih | extent_step

end CoreJS.Machine.Extent

end

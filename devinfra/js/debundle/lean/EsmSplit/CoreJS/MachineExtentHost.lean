module

public import EsmSplit.CoreJS.MachineExtent

@[expose] public section

namespace CoreJS.Machine.Extent

variable {W : World}

theorem toW (v : Val) : Extent (CoreJS.toW v : M W WVal) :=
  by
    intro s
    unfold CoreJS.toW
    split <;> try split
    all_goals exact unchanged rfl rfl

theorem fromW (v : WVal) : Extent (CoreJS.fromW v : M W Val) :=
  by
    intro s
    cases v <;> simp only [CoreJS.fromW]
    all_goals try split
    all_goals exact unchanged rfl rfl

theorem talk (t : Told) : Extent (CoreJS.talk t : M W Request) := fun _ => unchanged rfl rfl

theorem toldOf (t : Except Val Told) : Extent (CoreJS.toldOf t : M W Told) := by
  cases t with
  | ok => exact pure _
  | error => exact (toW _).bind fun _ => pure _

theorem fromWorld (result : HostResult) : Extent (CoreJS.fromWorld result : M W Val) := by
  cases result <;> exact fun _ => unchanged rfl rfl

end CoreJS.Machine.Extent

end

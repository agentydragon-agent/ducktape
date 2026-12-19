module

public import Operations.ScheduleFrontier

@[expose] public section

namespace ScheduleFrontier.Diagnostic

/-- The source slot and frontier before the first failed comparison. Check
occurrence coverage separately. -/
def firstBlocked (effect : Nat → Effect) (rank : Nat → Nat) (f : Frontier) :
    List Nat → Option (Nat × Frontier)
  | [] => none
  | i :: rest => if allowed f (rank i) (effect i) then
      firstBlocked effect rank (advance f (rank i) (effect i)) rest
    else some (i, f)

theorem none_iff (effect : Nat → Effect) (rank : Nat → Nat) (f : Frontier) (xs : List Nat) :
    firstBlocked effect rank f xs = none ↔ scan effect rank f xs = true := by
  induction xs generalizing f with
  | nil => simp [firstBlocked, scan]
  | cons i rest ih =>
    cases h : allowed f (rank i) (effect i) <;> simp [firstBlocked, scan, h, ih]

end ScheduleFrontier.Diagnostic

end

module

public import Operations.ScheduleFrontier

@[expose] public section

namespace ScheduleFrontier.Diagnostic

/-- The source slot and frontier before the first failed comparison. Check
occurrence coverage separately. -/
private def locate (effect : Nat → Effect) (rank : Nat → Nat) (f : Frontier) :
    List Nat → Option (Nat × Frontier)
  | [] => none
  | i :: rest => if allowed f (rank i) (effect i) then
      locate effect rank (advance f (rank i) (effect i)) rest
    else some (i, f)

/-- Only explain an actual refusal by the unmodified scan. -/
def firstBlocked (effect : Nat → Effect) (rank : Nat → Nat) (f : Frontier) (xs : List Nat) :=
  if scan effect rank f xs then none else locate effect rank f xs

theorem refused {effect rank f xs i atRow} (found : firstBlocked effect rank f xs = some (i, atRow)) :
    scan effect rank f xs = false := by
  cases h : scan effect rank f xs
  · rfl
  · simp [firstBlocked, h] at found

end ScheduleFrontier.Diagnostic

end

module

public import EsmSplit.CoreJS.ProgramLink

@[expose] public section

/-! Positions in a linked schedule. Planning inspects only unit identities.
The checker that consumes a script still proves each exchange and compares
the final schedule, including captured bindings, with its requested target. -/

namespace CoreJS.ExchangeScript

/-- Insertion into the requested order. Each inversion contributes exactly
one adjacent exchange. Positions refer to the schedule after prior exchanges. -/
def exchanges (remaining : List Nat) (start : Nat) : List Nat → Option (List Nat)
  | [] => if remaining.isEmpty then some [] else none
  | id :: ids => do
    let width ← remaining.findIdx? (· == id)
    let more ← exchanges (remaining.erase id) (start + 1) ids
    return ((List.range width).reverse.map (start + ·)) ++ more

/-- Plan once on the active units. The indices are only a proposal:
each consumer proves its own swaps and checks the resulting target. -/
def scriptFor (before after : List LinkedUnit) : Option (List Nat) :=
  exchanges (before.map (·.id)) 0 (after.map (·.id))

/-- The adjacent pair at a position in the current schedule. -/
structure Position (units : List LinkedUnit) where
  pre : List LinkedUnit
  left : LinkedUnit
  right : LinkedUnit
  tail : List LinkedUnit
  split : units = pre ++ left :: right :: tail

def position? (units : List LinkedUnit) (index : Nat) : Option (Position units) :=
  match rest : units.drop index with
  | a :: b :: tail => some ⟨units.take index, a, b, tail, by
      rw [← rest, List.take_append_drop]⟩
  | _ => none

end CoreJS.ExchangeScript

end

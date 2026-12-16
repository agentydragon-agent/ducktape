module

public import EsmSplit.CoreJS.ProgramLink
public import EsmSplit.CoreJS.StructuralRefusal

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

/-- The index is the position in the schedule after earlier swaps,
not a source unit id or the number of successful proof steps. -/
structure ExchangeRefusal where
  reason : String
  units : List Nat := []
  index : Option Nat := none
  scheduleDifference : Option LinkedBehavior.LinkedScheduleDifference := none

instance : Coe String ExchangeRefusal := ⟨fun reason => { reason }⟩

/-- Check one adjacent exchange at its current position. The verifier
chooses the proof required of that pair. Stop at the first failure,
without replaying earlier steps to recover the pair for diagnostics. -/
def checkAt {P : List LinkedUnit → LinkedUnit → LinkedUnit → List LinkedUnit → Prop}
    (units : List LinkedUnit) (index : Nat)
    (step : ∀ pre a b tail, Option (PLift (P pre a b tail))) :
    Except ExchangeRefusal (Σ pos : Position units, PLift (P pos.pre pos.left pos.right pos.tail)) := do
  let some pos := position? units index |
    throw { reason := "exchange index outside linked schedule", index := some index }
  let some proof := step pos.pre pos.left pos.right pos.tail |
    throw { reason := s!"move changes executable source order: cannot exchange units {pos.left.id} and {pos.right.id}"
            units := [pos.left.id, pos.right.id], index := some index }
  return ⟨pos, proof⟩

/-- Replay every proposed exchange against its current prefix, recording
refused pairs in order. Even a refused pair swaps for the next diagnostic.
An invalid position discards the inventory. This supplies no schedule proof. -/
def diagnoseWith (accepts : List LinkedUnit → LinkedUnit → LinkedUnit → Bool)
    (before : List LinkedUnit) (script : List Nat) : Option (Nat × Array (Nat × Nat)) := do
  let mut current := before.toArray
  let mut failures := #[]
  for index in script do
    let a ← current[index]?
    let b ← current[index + 1]?
    let pre := (current.extract 0 index).toList
    if !accepts pre a b then
      failures := failures.push (a.id, b.id)
    current := (current.set! index b).set! (index + 1) a
  return (script.length, failures)

end CoreJS.ExchangeScript

end

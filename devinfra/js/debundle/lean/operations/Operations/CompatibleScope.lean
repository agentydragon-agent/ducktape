module

public import Operations.OrderedExecution

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedMachine

open CoreJS

/-- Shared environments need no traversal. For different objects, first
try the existing grammar; unsupported statements retain exact equality as
a fallback even when the environments were allocated separately. -/
def compatibleRow (u v : LinkedUnit) : Bool :=
  withPtrEq u.env v.env (fun _ => supported u.stmt || decide (u.env = v.env))
    (fun h => by simp [h])

def compatibleByShape : List LinkedUnit → List LinkedUnit → Bool
  | [], [] => true
  | u :: us, v :: vs => compatibleRow u v && compatibleByShape us vs
  | _, _ => false

theorem compatibleByShape_eq (xs ys : List LinkedUnit) :
    compatibleByShape xs ys = compatible xs ys := by
  induction xs generalizing ys with
  | nil => cases ys <;> rfl
  | cons u us ih =>
    cases ys with
    | nil => rfl
    | cons v vs =>
      simp only [compatibleByShape, compatibleRow, withPtrEq, compatible, ih, Bool.or_comm]

end EsmSplit.Approaches.Operations.OrderedMachine

end

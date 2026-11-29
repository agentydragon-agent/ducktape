import EsmSplit.Fast

/-!
# Handwritten recipe boundary

`Spec` is the authored placement. A `Recipe` is a realization proposal for
that placement; it is checked before any source-specific constructor uses its
imports, exports, or schedule. Keeping the proposal as a small wrapper around
the existing `Plan` leaves room for a later author or generator without
making the serialized public spec format part of this boundary.
-/

namespace EsmSplit

structure Recipe where
  plan : Plan
  deriving Repr

structure RecipeCertificate (B : Bundle) (S : Spec) (recipe : Recipe) where
  realized : Recipe
  realizedEq : realized = recipe
  valid : Valid B S recipe.plan

/-- Check a realization proposal against the authored placement. The returned
certificate contains only the generic plan validity fact; source decoding and
program construction happen in the callers that need them. -/
def checkRecipe (B : Bundle) (S : Spec) (recipe : Recipe) :
    Except String (RecipeCertificate B S recipe) := do
  let .isTrue valid :=
    (inferInstance : Decidable (Valid B S recipe.plan)) |
      throw "authored source-unit plan is invalid"
  return ⟨recipe, rfl, valid⟩

end EsmSplit

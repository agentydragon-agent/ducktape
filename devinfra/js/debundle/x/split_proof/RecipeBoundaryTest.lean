import EsmSplit.PlanGlue
import EsmSplit.Recipe

private def entry := "entry.mjs"

private def worker := "worker.mjs"

private def bundle : EsmSplit.Bundle :=
  [ { src := "const first = 1;", defs := ["first"], effect := true },
    { src := "const second = 2;", defs := ["second"], effect := true },
    { src := "const result = 3;", defs := ["result"], effect := true } ]

private def authored : EsmSplit.Spec :=
  { entry
    modules :=
      [(worker, [.stmt 0]), (entry, [.stmt 1, .stmt 2])]
    order := [worker]
    sequential := true }

private def validRecipe : EsmSplit.Recipe :=
  { plan := EsmSplit.mkPlan bundle authored }

private def duplicateRecipe : EsmSplit.Recipe :=
  { plan :=
      EsmSplit.mkPlan bundle
        { authored with
          modules := [(worker, [.stmt 0]), (entry, [.stmt 0, .stmt 1, .stmt 2])] } }

private def test : IO Unit := do
  match EsmSplit.checkRecipe bundle authored validRecipe with
  | .error reason => throw (IO.userError s!"faithful recipe was rejected: {reason}")
  | .ok _ => pure ()
  match EsmSplit.checkRecipe bundle authored duplicateRecipe with
  | .ok _ => throw (IO.userError "duplicate-unit recipe was accepted")
  | .error _ => pure ()

def main : IO Unit :=
  test

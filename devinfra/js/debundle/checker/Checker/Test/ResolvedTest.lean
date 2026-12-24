module

meta import Checker.Resolved
meta import Checker.ImportProviders
import Checker.Resolved
import Checker.ImportProviders


open Debundle.Checker.Resolved

private def providerImports : List CoreJS.Import := [
  { source := "first.mjs", names := [("publicA", "localA"), ("unused", "notUsed")] },
  { source := "second.mjs", names := [("publicB", "localB")] },
  { source := "first.mjs", names := [("publicC", "localC")] },
  { source := "bare.mjs", names := [] },
]

private def usedLocals (name : CoreJS.Name) : Bool :=
  name == "localA" || name == "localB" || name == "localC"

-- Preserve provider order, combine repeated provider rows, and match imported
-- local names rather than their exported spellings.
#guard Debundle.Checker.ImportProviders.usedBy providerImports usedLocals == [
  { source := "first.mjs", names := [("publicA", "localA"), ("publicC", "localC")] },
  { source := "second.mjs", names := [("publicB", "localB")] },
]
#guard Debundle.Checker.ImportProviders.usedBy providerImports (fun _ => false) == []

private def duplicateTargetPlacement : ChunkPlacement := {
  chunk := "main"
  file := "entry.mjs"
  placement := {
    ownership := {
      chunk := "main"
      owners := ["left", "right"]
      units := #[{ ordinal := 0, owner := none }]
    }
    members := #[[]]
    imports := []
  }
}

private def duplicateTargetMove (owner : String) : Move := {
  chunk := "main"
  owner
  operation := {
    source := "entry.mjs"
    target := "shared.mjs"
    units := [1]
  }
  members := []
}

private def duplicateTargetEdge : Debundle.Checker.BackEdge := {
  module := "entry.mjs"
  publicName := "seed"
  binding := "seed"
  declaring := [⟨0⟩]
  readers := [("shared.mjs", [⟨1⟩])]
}

/-- A target claimed by more than one move has no exact owner attribution. -/
private def duplicateTargetHasNoExactOwner : Bool :=
  match explain [duplicateTargetPlacement]
    [duplicateTargetMove "left", duplicateTargetMove "right", duplicateTargetMove "third"]
    [duplicateTargetEdge] with
  | .ok ([row], _) => row.readerOwner.isNone && row.readerModule == "shared.mjs"
  | _ => false

#guard duplicateTargetHasNoExactOwner

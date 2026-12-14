module

import Operations.CallableCache
import Operations.CallablePromotion
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles
open EsmSplit.Approaches.Operations.CallablePromotion

private def entry := "entry.mjs"
private def target := "parts/make.mjs"
private def used := "function make() { return 7; }"
private def unused := "function spare() { /* 🌱 */ return 8; }"
private def expected : Entries := [((1, 1), used), ((2, 1), unused)]

private def fixture (other : String) (rename := false) : Except String CallableReceiver.Plan :=
  let source := "export {}; " ++ used ++ "\n" ++ other ++ "\nexport const answer = make();"
  let ops : List Operation := [.move ⟨entry, target, [1], .exact []⟩]
  let ops := if rename then ops ++ [.rename ⟨target, "make", "build"⟩] else ops
  CallableReceiver.prepare [(entry, source)] entry ops

/-- A fixed fixture expectation independent of the list under test. The full
connector must instead use its authenticated view derivation. -/
private def fixtureView : Derive := fun plan display =>
  if display == plan.final.startupDisplay then some expected else none

private inductive Outcome where
  | publish
  | incomplete
  | invalid
  deriving BEq

private def stage (root : System.FilePath) (label : String) (author plan : CallableReceiver.Plan)
    (entries : Entries) (outcome : Outcome) : IO Unit := do
  let parts ← author.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := root / label
  let verdict ← certifyOutput parts out (root / "work") fun tree => do
    if ← out.pathExists then throw (IO.userError s!"{label}: published before check")
    -- All negatives reach source checking with a valid physical replay.
    let _ ← IO.ofExcept (GraphRealization.check plan.input plan.initial plan.final tree)
    -- A partial list can pass per-entry checks, but never the view check.
    -- Conversely, do not let a view mismatch mask a bad per-entry validator.
    unless (check plan tree entries).isOk == (outcome != .invalid) do
      throw (IO.userError s!"{label}: unexpected per-entry result")
    unless (CallableCache.check plan tree entries).isOk == (outcome != .invalid) do
      throw (IO.userError s!"{label}: unexpected cached result")
    if label == "edited" then
      let _ ← IO.ofExcept (check plan tree [((1, 1), used)])
    return (checkView fixtureView plan tree entries).map fun _ => ()
  let accept := outcome == .publish
  unless verdict.isOk == accept && (← out.pathExists) == accept do
    throw (IO.userError s!"{label}: unexpected publication result {repr verdict}")
  if accept then
    unless ← (out / target).pathExists do throw (IO.userError "missing moved file")

private def limits : IO Unit := do
  let batch (n : Nat) : Entries := (List.range n).map fun unit => ((unit, 1), used)
  unless (bounds (batch maxEntries)).isOk && !(bounds (batch (maxEntries + 1))).isOk do
    throw (IO.userError "wrong count limit")
  let text := String.ofList (List.replicate (maxBytes / 4) '🌱')
  unless (bounds [((1, 1), text)]).isOk && !(bounds [((1, 1), text ++ "a")]).isOk do
    throw (IO.userError "wrong UTF-8 byte limit")
  let inner := "function () { /*" ++ String.ofList (List.replicate (maxBytes / 8) '🌱') ++ "*/ }"
  let outer := "function make() { return " ++ inner ++ "; }"
  unless (bounds [((1, 1), outer)]).isOk && !(bounds [((1, 1), outer), ((1, 2), inner)]).isOk do
    throw (IO.userError "nested text must be charged again")

public def main : IO Unit := IO.FS.withTempDir fun root => do
  limits
  let original ← IO.ofExcept (fixture unused)
  stage root "unchanged" original original expected .publish
  let edited ← IO.ofExcept (fixture (unused.replace "🌱" "🌲"))
  stage root "edited" edited original expected .invalid
  stage root "omitted" original original [((1, 1), used)] .incomplete
  stage root "empty" original original [] .incomplete
  let renamed ← IO.ofExcept (fixture unused true)
  stage root "renamed" renamed renamed expected .invalid
  stage root "missing" original original [((1, 1), used), ((2, 2), unused)] .invalid
  stage root "zero" original original [((1, 0), used)] .invalid
  stage root "duplicate" original original (expected ++ expected) .invalid
  stage root "swapped" original original [((1, 1), unused), ((2, 1), used)] .invalid

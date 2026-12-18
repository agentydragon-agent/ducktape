module

import Operations.LibraryBatch
import Operations.ScalarSchedule
import Lean.Data.Json

open EsmSplit.Approaches.Operations CoreJS CoreJS.LinkedBehavior AlignedScalarRows Lean

private def owner (p : Program) (id : Nat) :=
  (p.modules.find? fun m => m.body.any (·.1 == id)).map (·.name)

/-- Report both checks at the first plain attempt, which the ordinary batch tries
unconditionally. An accepted all-outcomes plain result short-circuits its retry. -/
private def inspect (input : LibraryBatch.Input) : IO Json := do
  let .batch moves requests order := Resolved.Step.batch input.steps | throw (IO.userError "expected batch")
  let s := input.initial
  match seen : s.inspectBatch input.existing moves requests order false with
  | .error why => return Json.mkObj [("preparation", toJson why.reason)]
  | .ok a =>
    let legacy := a.resume.get
    let scalar := ScalarSchedule.check a.pair
    let rows := sourceRows a.pair
    let target := targetRows a.pair
    let moved := rows.find? fun u => owner s.installed u.id != owner a.candidate u.id
    let location (id : Nat) := Json.mkObj [
      ("id", toJson id), ("from", toJson (owner s.installed id)), ("to", toJson (owner a.candidate id))]
    let unsupported := target.find? fun u => !supportedScope u (rowAt rows u.id)
    return Json.mkObj [
      ("moves", toJson moves.length), ("sourceRows", toJson rows.length), ("targetRows", toJson target.length),
      ("retain", toJson false), ("legacy", toJson (match legacy with | .ok x => x.label | .error e => e.reason)),
      ("scalar", toJson (match scalar with | .ok _ => "all-outcomes" | .error e => e)),
      ("sameOrder", toJson (ids rows == ids target)), ("firstMoved", toJson (moved.map (location ·.id))),
      ("firstUnsupportedScope", toJson (unsupported.map (location ·.id)))]

public def main (args : List String) : IO Unit := do
  let [entry, spec, edits, "--host-promise=ecmascript"] := args |
    throw (IO.userError "expected entry, spec dir, rename mode and --host-promise=ecmascript")
  unless ["--renames=on", "--renames=off"].contains edits do throw (IO.userError "unknown rename mode")
  let input ← LibraryBatch.load entry spec (edits == "--renames=on") [.ecmascript]
  IO.println (← inspect input).compress

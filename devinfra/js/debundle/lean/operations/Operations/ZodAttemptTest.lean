module

import Operations.LibraryBatch
import Operations.AttemptComparison
import Lean.Data.Json

open EsmSplit.Approaches.Operations CoreJS CoreJS.LinkedBehavior AlignedScalarRows Lean

private def owner (p : Program) (id : Nat) :=
  (p.modules.find? fun m => m.body.any (·.1 == id)).map (·.name)

private def inspect (input : LibraryBatch.Input) : IO Json := do
  let .batch moves imports order := Resolved.Step.batch input.steps | throw (IO.userError "expected atomic batch")
  let s := input.initial
  match seen : s.inspectBatch input.existing moves imports order false with
  | .error why => return Json.mkObj [("preparation", toJson why.reason)]
  | .ok a =>
    let verdict := AttemptComparison.ofInspection seen
    let src := sourceRows a.pair
    let dst := targetRows a.pair
    let location (id : Nat) := Json.mkObj [
      ("id", toJson id), ("from", toJson (owner s.installed id)), ("to", toJson (owner a.candidate id)),
      ("ordinal", toJson ((s.locateUnit (.ofNat id)).map (·.2.toNat))),
      ("span", toJson ((s.locateUnitSource (.ofNat id)).toOption.bind fun u =>
        u.node.span.map fun b => [b.start, b.stop])),
      ("sourcePosition", toJson (src.findIdx? (·.id == id))), ("targetPosition", toJson (dst.findIdx? (·.id == id)))]
    let common := dst.map fun u => rowAt src u.id
    let unsupported := (dst.zip common).find? fun (u,v) => !supportedScope u v
    let moved := src.find? fun u => owner s.installed u.id != owner a.candidate u.id
    return Json.mkObj [
      ("moves", toJson moves.length), ("sourceRows", toJson src.length), ("targetRows", toJson dst.length),
      ("retain", toJson verdict.retain),
      ("legacy", toJson (match verdict.legacy with | .ok x => x.label | .error e => e.reason)),
      ("scalar", toJson (match verdict.scalar with | .ok x => x.label | .error e => e)),
      ("sameOrder", toJson (ids src == ids dst)), ("firstMoved", toJson (moved.map (location ·.id))),
      ("alignedUnitDifference", toJson ((firstLinkedScheduleDifference dst common).map (·.reason))),
      ("firstUnsupportedScope", toJson (unsupported.map (location ·.1.id)))]

public def main (args : List String) : IO Unit := do
  let entry :: spec :: ids := args | throw (IO.userError "expected bundle, spec directory and host promise IDs")
  let promises ← IO.ofExcept (ids.mapM HostPromise.ofId)
  IO.println (← inspect (← LibraryBatch.load entry spec false promises)).compress

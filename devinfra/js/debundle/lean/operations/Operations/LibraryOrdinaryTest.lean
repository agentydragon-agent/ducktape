module

import EsmSplit.CoreJS.SyntaxMatch
import Operations.AttemptComparison
import Operations.LibraryBatch
import Operations.Receipt
import Operations.SelectorReadback

open EsmSplit.Approaches.Operations CoreJS CoreJS.LinkedBehavior AlignedScalarRows Lean

/-- Inspect the first fixed plan. Report an occurrence in terms of both actual
schedules and its original file, never its position in an ID-sorted table. -/
private def ordinary (input : LibraryBatch.Input) : IO Json := do
  let s := input.initial
  let op := Resolved.Step.batch input.steps
  let .batch moves imports order := op | throw (IO.userError "expected an atomic batch")
  match seen : s.inspectBatch input.existing moves imports order false with
  | .error why => throw (IO.userError why.reason)
  | .ok a =>
    let v := AttemptComparison.ofInspection seen
    let src := sourceRows a.pair
    let dst := targetRows a.pair
    let location (id : Nat) := Json.mkObj [
      ("id", toJson id), ("source", toJson ((s.locateUnit (.ofNat id)).map (·.1))),
      ("ordinal", toJson ((s.locateUnit (.ofNat id)).map (·.2.toNat))),
      ("span", toJson ((s.locateUnitSource (.ofNat id)).toOption.bind fun u =>
        u.node.span.map fun b => [b.start, b.stop])),
      ("target", toJson ((a.candidate.modules.find? (·.body.any (·.1 == id))).map (·.name))),
      ("before", toJson (src.findIdx? (·.id == id))), ("after", toJson (dst.findIdx? (·.id == id)))]
    let scope := dst.find? fun u => !supportedScope u (rowAt src u.id)
    -- The exact, accepted ordinary run is the early return of executePreferred.
    -- Its source-order proposal does not inspect a chunk on this path.
    let (run, _) ← IO.ofExcept ((SelectorReadback.execute s input.existing false input.steps).mapError (·.refusal.reason))
    let selectedPlain := (SyntaxMatch.programEq run.state.layout.installed a.candidate).isSome
    let exact := s.startupUnits == run.state.startupUnits
    let checks := Receipt.checks (Receipt.index input.steps) false run.steps.toList
    return Json.mkObj [
      ("checks", toJson (checks.map Receipt.Check.toJson)), ("moves", toJson moves.length),
      ("rows", toJson [src.length, dst.length]), ("sameOrder", toJson (ids src == ids dst)),
      ("retain", toJson v.retain),
      ("legacy", toJson (match v.legacy with | .ok k => k.label | .error e => e.reason)),
      ("scalar", toJson (match v.scalar with | .ok k => k.label | .error e => e)),
      ("firstScope", toJson (scope.map (location ·.id))), ("first", toJson (src.head?.map (location ·.id))),
      ("selectedPlain", toJson selectedPlain), ("exactStartup", toJson exact)]

public def main (args : List String) : IO Unit := do
  let entry :: spec :: "--renames=on" :: ids := args | throw (IO.userError "expected entry, spec, rename mode and promises")
  let host ← IO.ofExcept (ids.foldlM (fun (ps : HostPromises) id => do ps.add (← HostPromise.ofId id)) {})
  IO.println (← ordinary (← LibraryBatch.load entry spec true host.given)).compress

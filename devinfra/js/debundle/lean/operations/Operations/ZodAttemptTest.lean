module

import Operations.LibraryBatch
import Operations.AttemptComparison
import Lean.Data.Json

open EsmSplit.Approaches.Operations CoreJS CoreJS.LinkedBehavior AlignedScalarRows Lean

private def owner (p : Program) (id : Nat) :=
  (p.modules.find? fun m => m.body.any (·.1 == id)).map (·.name)

/-- First rejected prefix of the actual scalar scan; then identify a prior
slot that would suffice on its own to reject the same row. -/
private def crossing (x : ScheduleFrontier.ScheduleIndex) (rows : List LinkedUnit)
    (location : Nat → Json) : Option Json := Id.run do
  let effect := fun i => ScalarSchedule.effect (rowAt rows (ScheduleFrontier.ScheduleIndex.slot x.sourceKeys i))
  let mut f : ScheduleFrontier.Frontier := {}
  for i in x.source do
    let r := x.rank i
    let e := effect i
    unless ScheduleFrontier.allowed f r e do
      let prior := (List.range i).find? fun j =>
        !ScheduleFrontier.allowed (ScheduleFrontier.advance {} (x.rank j) (effect j)) r e
      let describe := fun j => Json.mkObj [
        ("occurrence", location (ScheduleFrontier.ScheduleIndex.slot x.sourceKeys j)),
        ("barrier", toJson (effect j).isNone)]
      return some (Json.mkObj [("earlier", toJson (prior.map describe)), ("current", describe i)])
    f := ScheduleFrontier.advance f r e
  return none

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
    let moved := src.find? fun u => owner s.installed u.id != owner a.candidate u.id
    -- GraphState.batch suppresses retained motion when the two planned
    -- module walks agree. Inspecting that plan here is an offline diagnostic.
    let retry ← match kept : s.inspectBatch input.existing moves imports order true with
      | .error e => pure (Json.mkObj [("preparation", toJson e.reason)])
      | .ok b => do
        let same := b.program.evalOrder == a.program.evalOrder
        if same then pure (Json.mkObj [("sameEvalOrder", toJson true)])
        else
          let v := AttemptComparison.ofInspection kept
          pure (Json.mkObj [("sameEvalOrder", toJson false),
            ("legacy", toJson (match v.legacy with | .ok k => k.label | .error e => e.reason)),
            ("scalar", toJson (match v.scalar with | .ok k => k.label | .error e => e))])
    return Json.mkObj [
      ("retry", retry), ("moves", toJson moves.length), ("sourceRows", toJson src.length), ("targetRows", toJson dst.length),
      ("retain", toJson verdict.retain),
      ("legacy", toJson (match verdict.legacy with | .ok x => x.label | .error e => e.reason)),
      ("scalar", toJson (match verdict.scalar with | .ok x => x.label | .error e => e)),
      ("sameOrder", toJson (ids src == ids dst)), ("firstMoved", toJson (moved.map (location ·.id))),
      ("legacyNamed", toJson (match verdict.legacy with
        | .error e => e.scheduleFailure.map fun (fail : ScheduleFailure) => fail.namedUnits.map (fun (u : ScheduleUnit) => location u.id)
        | .ok _ => none)),
      ("firstConflict", toJson (crossing (ScalarSchedule.slots a.pair) src location))]

public def main (args : List String) : IO Unit := do
  let entry :: spec :: ids := args | throw (IO.userError "expected bundle, spec directory and host promise IDs")
  let promises ← IO.ofExcept (ids.mapM HostPromise.ofId)
  IO.println (← inspect (← LibraryBatch.load entry spec false promises)).compress

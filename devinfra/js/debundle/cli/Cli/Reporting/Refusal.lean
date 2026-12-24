module

public import Checker.Diagnostics.Refusal
import Checker.Schedule.Report

public section

open Debundle.Checker

namespace Debundle.Cli

def _root_.Debundle.Checker.BackEdge.toJson (edge : BackEdge) : Lean.Json :=
  Lean.Json.mkObj [
    ("module", .str edge.module), ("publicName", .str edge.publicName), ("binding", .str edge.binding),
    ("declaringUnits", Lean.toJson (edge.declaring.map FileUnitOrdinal.toNat)),
    ("readers", .arr (edge.readers.map fun (m, units) =>
      Lean.Json.mkObj [("module", .str m), ("units", Lean.toJson (units.map FileUnitOrdinal.toNat))]).toArray)]

def _root_.Debundle.Checker.DependencyRow.toJson (row : DependencyRow) : Lean.Json :=
  Lean.Json.mkObj <|
    [("readerModule", .str row.readerModule)] ++
    (row.readerOwner.map fun owner =>
      [("readerChunk", .str owner.chunk), ("readerOwner", .str owner.owner)]).getD [] ++
    [("readerUnits", Lean.toJson (row.readerUnits.map FileUnitOrdinal.toNat)), ("binding", .str row.binding)] ++
    (row.readable.map fun readable => [("readable", .str readable)]).getD [] ++
    [("chunk", .str row.chunk), ("module", .str row.module),
     ("declaringUnit", Lean.toJson row.declaringUnit.toNat), ("status", .str row.standing.status)] ++
    (match row.standing with
      | .unclaimed => []
      | .excluded owner | .refused owner _ | .owned owner => [("owner", .str owner)]) ++
    (match row.standing with
      | .refused _ reason => [("ownerRefusal", .str reason)]
      | _ => [])

private def OwnerSelectors.toJson (selectors : OwnerSelectors) : Lean.Json :=
  Lean.Json.mkObj [("unit", Lean.toJson selectors.unit.toNat),
    ("bindings", .arr (selectors.bindings.map fun (source, readable) =>
      Lean.Json.mkObj [("source", .str source), ("readable", .str readable)]).toArray)]

private def ClosurePathNode.toJson (path : ClosurePathNode) : Lean.Json :=
  Lean.Json.mkObj <| [
    ("chunk", .str path.chunk), ("module", .str path.module),
    ("root", Lean.toJson path.root.toNat), ("unit", Lean.toJson path.unit.toNat)] ++
    path.parent.toList.map fun parent => ("parent", Lean.toJson parent.toNat)

private def ClosureCycle.toJson (cycle : ClosureCycle) : Lean.Json :=
  Lean.Json.mkObj [
    ("chunk", .str cycle.chunk), ("module", .str cycle.module),
    ("root", Lean.toJson cycle.root.toNat), ("from", Lean.toJson cycle.edgeFrom.toNat),
    ("to", Lean.toJson cycle.edgeTo.toNat)]

private def BlockerPath.toJson (path : BlockerPath) : Lean.Json :=
  Lean.Json.mkObj <| [
    ("chunk", .str path.chunk), ("readerModule", .str path.readerModule),
    ("module", .str path.module), ("binding", .str path.binding),
    ("declaringUnit", Lean.toJson path.declaringUnit.toNat),
    ("status", .str path.standing.status),
    ("readerUnits", Lean.toJson (path.readerUnits.map FileUnitOrdinal.toNat))] ++
    path.readable.toList.map fun readable => ("readable", .str readable)

private def DestinationDependencyGroup.toJson (group : DestinationDependencyGroup) : Lean.Json :=
  Lean.Json.mkObj [
    ("chunk", .str group.chunk), ("owner", .str group.owner),
    ("readerModule", .str group.readerModule),
    ("readerUnits", Lean.toJson (group.readerUnits.map FileUnitOrdinal.toNat)),
    ("selectors", .arr (group.selectors.map OwnerSelectors.toJson).toArray),
    ("blockers", .arr (group.blockers.map BlockerPath.toJson).toArray),
    ("paths", .arr (group.paths.map ClosurePathNode.toJson).toArray),
    ("cyclePaths", .arr (group.cyclePaths.map ClosurePathNode.toJson).toArray),
    ("cycles", .arr (group.cycles.map ClosureCycle.toJson).toArray)]

def _root_.Debundle.Checker.DependencyClosure.toJson (closure : DependencyClosure) : Lean.Json :=
  Lean.Json.mkObj [("destinations", .arr (closure.destinations.map DestinationDependencyGroup.toJson).toArray)]

def _root_.Debundle.Checker.Refusal.fields (r : Refusal) : List (String × Lean.Json) :=
  let dependencies := r.missingDependencies.map (·.map DependencyRow.toJson) |>.getD (r.backEdges.map (·.toJson))
  let blocker := if r.kind == .publicExports then [("blocker", Lean.Json.str "export-mismatch")]
    else if r.scheduleFailure.isSome then [("blocker", Lean.Json.str "schedule-proof")]
    else []
  ("reason", .str r.reason) :: blocker ++
    (r.implicated.map fun moves => [("implicated", Lean.toJson moves)]).getD [] ++
    [("primaryCause", .str r.primaryCause.label)] ++
    (if dependencies.isEmpty then [] else [("missingDependencies", .arr dependencies.toArray)]) ++
    (r.dependencyClosure.map fun closure => [("dependencyClosure", closure.toJson)]).getD [] ++
    (r.scheduleFailure.map fun detail => [("scheduleFailure", detail.toJson)]).getD []

end Debundle.Cli

end

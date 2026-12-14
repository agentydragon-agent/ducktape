module

import Operations.Discover
import Operations.Graph
import EsmSplit.ModuleFiles
import EsmSplit.CoreJS.ModuleLocation
import EsmSplit.CoreJS.HostPromise

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS
open Lean (Json toJson)

/-- Inspect the fully decoded input, including references in deferred bodies.
The operation checker still validates every proposed move and dependency. -/
private def describe (part : GraphPart) : Except String Json := do
  let summaries ← part.summaries.get
  let decl := UnitSummaries.declIdx summaries.toList
  let needs := fun (names : List String) =>
    (names.filterMap fun name => (decl.getD name []).head?).eraseDups
  -- Classify local bindings before projecting to ordinals: an alias
  -- publishes only its own local, even in a destructuring declaration.
  let exported := part.original.exports.map Prod.snd
  let published : Std.TreeSet String := exported.foldl (·.insert ·) ∅
  let mut units := #[]
  for (ordinal, stmt) in ← graphUnitsToFileOrdinals part.base part.file.nodes.size part.original.body do
    let i := ordinal.toNat
    let some top := part.file.nodes[i]? | throw "missing source node"
    let node := ESTree.Node.ofModuleItem top.item
    let origin : ModuleInput.Location := ⟨part.file.name, part.emptyMap⟩
    let dependent := ModuleLocation.dependent part.absent node
    let fixed := dependent && !(ModuleLocation.relocatable part.absent origin node && !stmt matches .opaque ..)
    let summary := summaries[i]!
    let reads := summary.eager ++ summary.lazy
    let foreign := part.original.imports.filter fun req => req.names.any (stmt.free.contains ·.2)
    units := units.push <| Json.mkObj [
      ("id", toJson i), ("dependent", toJson dependent), ("fixed", toJson fixed),
      ("needs", toJson (needs reads)),
      ("privateNeeds", toJson (needs (reads.filter fun name => !published.contains name))),
      ("writes", toJson (needs summary.assigns)),
      ("external", toJson ((foreign.map (·.source)).eraseDups))]
  return Json.mkObj [
    ("source", toJson part.file.name), ("imports", toJson ((part.original.imports.map (·.source)).eraseDups)),
    ("exports", toJson (needs exported)), ("units", Json.arr units)]

public def main (args : List String) : IO Unit := do
  let file :: ids := args | throw (IO.userError "expected entry and promise IDs")
  let path := System.FilePath.mk file
  let some name := path.fileName | throw (IO.userError "missing entry name")
  let promises ← IO.ofExcept (ids.mapM HostPromise.ofId)
  let parsed ← loadModule path
  let entry ← IO.ofExcept (GraphModule.fromAST name parsed.program parsed.writtenImports)
  let deps ← IO.ofExcept entry.dependencies
  let input ← discover entry deps (path.parent.getD ".") false [] (HostPromise.importMetaAbsentKeys promises)
  let initial ← IO.ofExcept (GraphState.init promises name input)
  let files ← IO.ofExcept (initial.parts.mapM describe)
  IO.println (Json.arr files).compress

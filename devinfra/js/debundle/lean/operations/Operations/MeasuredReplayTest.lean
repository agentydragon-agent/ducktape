module

import Operations.MeasuredSchedule
import Operations.SelectorResolution
import Operations.SelectorSpecTree
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import Hash.Sha256.Fast
import Hash.Sha256.Hex

open Lean (Json)
open EsmSplit EsmSplit.Approaches.Operations CoreJS ModuleFiles

private def digest (text : String) :=
  Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 text.toUTF8)

-- Resolve the single authored chunk independently of the stock verdict.
-- The latter supplies a cross-check on the selected moves, never a plan.
private def plan (tree : AuthoredSpec.Tree) (entry text : String) (report : Json) :
    Except String CallableReceiver.Plan := do
  let sources := [(entry, text)]
  let input ← CallableReceiver.parse sources
  let some (file, _, _) := input.files[0]? | throw "missing entry"
  let chunk := tree.config.mainChunkId
  unless tree.modules.all (·.chunk == chunk) do throw "expected one authored chunk"
  let modules := tree.modules.map fun m =>
    ({ path := m.path, canonicalPath := some m.canonicalPath, spec := m.contents } : SelectorCandidates.ModuleSpec)
  let some (_, importOrder) := tree.config.importOrder.find? (·.1 == chunk) | throw "missing import order"
  let (placement, receipt) ← (SelectorOutput.resolveChunkWithDiagnostics {
    chunk, program := file.ast, modules, importOrder, sourceSha256 := some (digest text)
    chunkImports := (tree.config.chunkImports.find? (·.1 == chunk)).map (·.2) }).mapError (·.reason)
  let authored ← SelectorResolution.certify input modules ⟨chunk, entry, placement⟩ receipt
  let steps ← Resolved.steps input [authored.chunk] [⟨chunk, entry⟩] []
  let moves := steps.flatMap (·.moves)
  unless !moves.isEmpty && SelectorResolution.retained [authored] moves &&
      (Resolved.renames moves).isEmpty && (← report.getObjVal? "moves") == Lean.toJson (moves.map (·.toJson)) do
    throw "expected the same authored moves without renames"
  let ops := SelectorReadback.operations false steps
  let p ← CallableReceiver.prepare sources entry ops
  discard <| SelectorReadback.check [authored.chunk] moves ops p.final
  return p

-- The test first requires strict CLI validation and exact round-trip of
-- every measured field. Project just this fixture's admitted capabilities.
private def profile (report : Json) : Except String (List HostPromise × NodeObservations) := do
  let deployment ← report.getObjVal? "deployment"
  unless (← deployment.getObjValAs? String "profile") == "node-isolated-vm" do throw "wrong realm"
  for key in ["globalConstructors", "constructorBindings", "dataViewPrototypeTag",
              "tagLookup", "inheritedCall", "weakMapToString"] do
    discard <| deployment.getObjVal? key
  let tagged : List (String × NativeSource.Receiver) :=
    [("defineProperty", .defineProperty), ("create", .create), ("dataView", .dataView),
     ("promise", .promise), ("map", .collection .map), ("set", .collection .set)]
  let sources := [("weakMap", .collection .weakMap), ("object", .object)] ++ tagged
  for (key, receiver) in sources do
    let row ← deployment.getObjVal? (key ++ "Source")
    unless (← row.getObjValAs? String "receiver") == receiver.identity &&
        (← row.getObjValAs? String "source") == receiver.source do throw "wrong native source"
  let tags ← tagged.mapM fun (key, receiver) => do
    let row ← deployment.getObjVal? (key ++ "Tag")
    let own ← row.getObjValAs? Bool "own"
    let ordinaryCallable ← row.getObjValAs? Bool "ordinaryCallable"
    return (receiver, ({ own, ordinaryCallable } : MethodTag))
  let mut host : HostPromises := {}
  for row in ← (← report.getObjVal? "hostPromises").getArr? do
    if (← row.getObjVal? "impliedBy") == .null then
      host ← host.add (← HostPromise.ofId (← row.getObjValAs? String "id"))
  return (host.given, {
    globals := [.dataView, .arrayBuffer], dataViewPrototypeTag := true,
    weakMapTag := true, inheritedCall := true, weakMapToString := true, tags,
    extraSources := sources.map Prod.snd })

private def evidence (p : CallableReceiver.Plan) (tree : Readback)
    (ps : List HostPromise) (o : NodeObservations) (rows : Json) : Except String Json := do
  let tape ← MeasuredClock.parse rows
  let checked ← MeasuredSchedule.check p tree p.final.startupDisplay ps o tape 100000
  have _ := checked.both
  let jobs := checked.jobs
  return Json.mkObj [
    ("clock", rows), ("consumed", Lean.toJson checked.state.world.state.1.2.nowConsumed),
    ("replyBits", Lean.toJson (checked.state.world.state.2.seen.reverse.map toString)),
    ("sources", Lean.toJson checked.rows.length), ("frames", Lean.toJson jobs.frames),
    ("reactions", Lean.toJson jobs.reactions), ("resolvers", Lean.toJson jobs.resolvers),
    ("callbacks", Lean.toJson jobs.callbacks), ("pendingCopy", .bool jobs.pendingCopy)]

public def main (args : List String) : IO Unit := do
  let [input, spec, strict, clocks, dest] := args | throw (IO.userError "missing replay test arguments")
  let some name := (System.FilePath.mk input).fileName | throw (IO.userError "missing entry")
  let root := System.FilePath.mk spec
  let report ← IO.ofExcept (Json.parse (← IO.FS.readFile strict))
  let (ps, o) ← IO.ofExcept (profile report)
  let cases ← IO.ofExcept ((Json.parse clocks).bind Json.getArr?)
  if cases.isEmpty then throw (IO.userError "missing clock cases")
  let authored ← AuthoredSpec.loadTree (root / "config.yaml") (root / "modules")
  let text ← IO.FS.readFile input
  let p ← IO.ofExcept (plan authored name text report)
  let parts ← p.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      p.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let result ← certifyOutput parts dest "replay" fun tree => pure do
    let runs ← cases.mapM (evidence p tree ps o)
    let files ← tree.files.toList.mapM fun (key, file) => do
      let some source := file.sourceText | throw "missing staged text"
      pure (key, Json.str (digest source))
    return Json.mkObj [("input", .str (digest text)), ("files", Json.mkObj files), ("runs", .arr runs)]
  IO.println (← IO.ofExcept result).compress

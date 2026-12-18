module

import Operations.GraphRealization
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

namespace EsmSplit.Approaches.Operations.ConstWriter

open CoreJS ModuleFiles

private def entry := "entry.mjs"
private def writer := "main/writer.mjs"

private inductive Control where
  | good | missingReport | extraSite

/-- A missing report tests the accounting gate alone: the files and decoded program
remain untouched. The extra site changes actual staged bytes; the parser still
reports the same imported name, but the expected ordinal list has no second slot. -/
private def examine (control : Control) (input : GraphInput) (initial final : GraphState)
    (tree : Readback) : IO (Except String Unit) := do
  let check := fun t => (GraphRealization.check input initial final t).map fun _ => ()
  unless tree.writtenImports.get? writer == some ["initial"] do
    throw (IO.userError "expected the native report of the imported write")
  let _ ← IO.ofExcept (check tree)
  match control with
  | .good => return .ok ()
  | .missingReport =>
    return check { tree with writtenImports := tree.writtenImports.insert writer [] }
  | .extraSite =>
    let path := tree.directory / writer
    IO.FS.writeFile path ((← IO.FS.readFile path) ++ "\ninitial = 3;\n")
    let parsed ← loadModule path
    let some writes := parsed.writtenImports | throw (IO.userError "missing parser report")
    unless writes == ["initial"] do throw (IO.userError "extra site changed the reported names")
    return check { tree with
      files := tree.files.insert writer parsed.program
      writtenImports := tree.writtenImports.insert writer writes }

private def suite (source root : System.FilePath) : IO Unit := do
  let parsed ← loadModule source
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program parsed.writtenImports)
  let raw ← IO.ofExcept (({} : GraphInput).push file)
  let input := raw.finishLowering entry
  let initial ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let final ← IO.ofExcept ((initial.apply (.move ⟨entry, writer, [1], .exact [entry]⟩) []).mapError (·.reason))
  unless (literalSplit? final.parts).isSome do throw (IO.userError "missing accepted writer route")
  let parts ← final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes } : OutputPart)
  for (name, control, expected) in [
      ("accepted", Control.good, none),
      ("omitted", .missingReport, some "written imports do not match the writer site"),
      ("duplicate", .extraSite, some "statement 3: emitted body length differs from the placement")] do
    let out := root / name
    let verdict ← certifyOutput parts out (root / "work") (examine control input initial final)
    match expected, verdict with
    | none, .ok () => unless ← (out / writer).pathExists do throw (IO.userError "writer not promoted")
    | some why, .error actual =>
      unless actual == why do throw (IO.userError s!"{name}: {actual}")
      if ← out.pathExists then throw (IO.userError s!"{name}: promoted rejected files")
    | _, _ => throw (IO.userError s!"{name}: unexpected verdict {repr verdict}")

end EsmSplit.Approaches.Operations.ConstWriter

public def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "expected literal.mjs")
  IO.FS.withTempDir (EsmSplit.Approaches.Operations.ConstWriter.suite path)

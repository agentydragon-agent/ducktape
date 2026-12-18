module

import Operations.PreparedReadback
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import NativeJs.Input

open CoreJS EsmSplit EsmSplit.Approaches.Operations ModuleFiles

private def suite (root : System.FilePath) : IO Unit := do
  let entry := "entry.mjs"
  let owner := "values.mjs"
  let parsed ← IO.ofExcept (NativeJs.resolveSource "const a = 2; const b = 9; export const result = a + b;")
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let source ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  -- Public planner returns provisional parts. No applyAll, motion or startup.
  let (_, parts) ← IO.ofExcept ((source.inferredImports [] [⟨entry, owner, [0,1], .exact []⟩]).mapError (·.reason))
  let v := PreparedReadback.view source parts
  let program := v.checked.program
  let some dep := program.find owner | throw (IO.userError "missing generated provider")
  unless dep.body.map Prod.fst == [0,1] do throw (IO.userError "wrong prepared owner")
  let outputs ← parts.toList.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      source.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes } : OutputPart)
  match install : LinkedInput.installTemplates program source.templates with
  | .error why => throw (IO.userError why)
  | .ok candidate =>
    for redirect in [false, true] do
      let out := root / "out"
      let verdict ← certifyOutput (α := Unit) outputs out (root / "work") fun tree => do
        let ⟨physical⟩ ← IO.ofExcept (PreparedReadback.check input source parts program tree)
        have _installed := physical.installed install
        if !redirect then
          let .error "prepared parts differ from the inspected program" :=
              PreparedReadback.check input source parts source.checked.program tree |
            throw (IO.userError "misidentified the inspected program")
          return .error "inspection complete; no publication"
        let path := tree.directory / entry
        let text ← IO.FS.readFile path
        let edit := text.replace "a, b" "b as a, b"
        if edit == text then throw (IO.userError s!"missing generated import: {text}")
        IO.FS.writeFile path edit
        let parsed ← loadModule path
        let some report := parsed.writtenImports | throw (IO.userError "missing parser report")
        let changed := { tree with
          files := tree.files.insert entry parsed.program
          writtenImports := tree.writtenImports.insert entry report }
        let decoded ← IO.ofExcept (GraphRealization.decode input v changed)
        unless decoded.fileUnitPlacements == program.fileUnitPlacements do
          throw (IO.userError "redirect changed the placement")
        return (PreparedReadback.check input source parts program changed).map fun _ => ()
      let expected := if redirect then "reread output differs from the constructed CoreJS program"
        else "inspection complete; no publication"
      let .error actual := verdict | throw (IO.userError "inspection promoted output")
      unless actual == expected && !(← out.pathExists) do throw (IO.userError s!"unexpected verdict: {actual}")

public def main : IO Unit := IO.FS.withTempDir suite

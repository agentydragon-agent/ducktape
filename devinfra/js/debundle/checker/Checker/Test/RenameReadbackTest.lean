module

import Checker.Graph
import Checker.Rename
import EsmSplit.CoreJS.Modules.ConstructedOutput
import EsmSplit.ESTree.OutputCheck
import EsmSplit.ESTree.Print
import EsmSplit.ESTreeEmit
import NativeJs.Input

open Debundle.Request

open Debundle.Checker

private def opaqueFreeNameCheck : Except String Unit := do
  let parsed ← NativeJs.resolveSource
    "function customName(value) { return value; }\nconst data = customName(obj).sort((a, b) => a - b);"
  let file ← GraphModule.fromAST "entry.mjs" parsed.program (some parsed.writtenImports.toList)
  let [functionNode, initializerNode] := file.nodes.toList | throw "expected two source units"
  let .statement functionStmt := functionNode.item | throw "expected the named function declaration"
  let .statement initializerStmt := initializerNode.item | throw "expected the opaque initializer"
  let opaqueStmt ← CoreJS.OpaqueInput.unit 1 initializerStmt
  let .opaque _ _ _ free _ := opaqueStmt | throw "initializer did not lower to an opaque unit"
  unless free.contains "customName" do throw "opaque initializer lost its free function reference"
  let opaqueModule : CoreJS.Module := {
    name := file.name
    imports := []
    body := [(1, opaqueStmt)]
    exports := []
  }
  let facts := RenameFacts.ofNodes file.nodes
  unless facts.named.contains "customName" && facts.declaring.contains "customName" do
    throw "source scan lost the named function declaration"
  let op : RenameOperation := ⟨file.name, "customName", "transform"⟩
  match op.check facts [] (fun unit => unit == 0) (opaqueMeans [opaqueModule]) with
  | .error refusal =>
    unless refusal.category == .opaqueName do throw refusal.reason
  | .ok _ => throw "renamed a function whose free reference is opaque"
  let declarationStmt ← CoreJS.OpaqueInput.unit 0 functionStmt
  let declarationModule : CoreJS.Module := {
    name := file.name
    imports := []
    body := [(0, declarationStmt)]
    exports := []
  }
  unless opaqueMeans [declarationModule] "customName" do
    throw "opaque function declaration no longer counts as a possible name observer"

-- Both bindings start at 1. Changing only the local side of an export
-- specifier preserves its public name and initial value but selects another cell.
private def check : Except String Unit := do
  opaqueFreeNameCheck
  let source := "let left = 1; let right = 1; export { left as selected, right as backup };"
  let parsed ← NativeJs.resolveSource source
  let file ← GraphModule.fromAST "entry.mjs" parsed.program (some parsed.writtenImports.toList)
  let input ← ({} : GraphInput).push file
  let initial ← GraphState.init [] file.name input
  let moved ← (initial.apply (.move ⟨file.name, "cells.mjs", [0, 1], .declared []⟩) []).mapError (·.reason)
  let requests : List RenameOperation :=
    [⟨"cells.mjs", "left", "temp"⟩, ⟨"cells.mjs", "temp", "current"⟩, ⟨"cells.mjs", "right", "other"⟩]
  let state ← requests.foldlM (fun s op => (s.rename (RenameFacts.ofNodes ·.nodes) op).mapError (·.reason)) moved
  let graph := state.checked
  let [part] := graph.parts | throw "expected one original module"
  let planned ← EsmSplit.ESTreeEmit.corePrograms graph.program graph.nodes source (some file.name) part.renames.display
  let original ← ESTree.OutputCheck.original source part.renames
  let mut files : ESTree.Files := ∅
  for (name, ast) in planned.toList do
    let text ← ESTree.Print.program original ast
    let read ← NativeJs.resolveSource text
    let verified ← ESTree.OutputCheck.compare original ast read.program
    files := files.insert name (restoreProgram part.renames.restore (· == "cells.mjs") name verified)
  discard <| CoreJS.ConstructedOutput.checkConstructedOutput files graph.program .openWorldReferences

  let some entry := planned.get? file.name | throw "missing entry"
  let text ← ESTree.Print.program original entry
  let changed := text.replace "current as selected" "other as selected"
  if changed == text then throw s!"missing renamed export in {text}"
  let edited ← NativeJs.resolveSource changed
  let .error reason := ESTree.OutputCheck.compare original entry edited.program |
    throw "accepted a retargeted export in the printed entry"
  unless reason.contains "module syntax differs" do throw reason
  -- Exercise the independent identity check even though the syntax check already refused.
  let restored := restoreProgram part.renames.restore (· == "cells.mjs") file.name edited.program
  let .error "reread output differs from the constructed CoreJS program" :=
      CoreJS.ConstructedOutput.checkConstructedOutput (files.insert file.name restored) graph.program .openWorldReferences |
    throw "expected a CoreJS identity mismatch for the retargeted export"

public def main : IO Unit := IO.ofExcept check

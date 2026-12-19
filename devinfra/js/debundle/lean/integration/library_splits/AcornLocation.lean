module

import Operations.OperationLog
import Operations.PreparedReadback
import Operations.ScalarTree

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles

-- The original #446 export list stays in entry; it is metadata, not an executable row.
private def owners : List (String × List Nat × List (String × List String)) :=
  [("whitespace.mjs", [22, 23], []),
   ("location.mjs", [35, 36, 37, 38], [("whitespace.mjs", ["nextLineBreak"])]),
   ("entry.mjs", List.range 22 ++ List.range' 24 11 ++ List.range' 39 407,
    [("whitespace.mjs", ["nextLineBreak", "isNewLine"]),
     ("location.mjs", ["SourceLocation", "getLineInfo", "Position"])])]

public def main (args : List String) : IO Unit := do
  let [file, request, root, review] := args | throw (IO.userError "expected source, batch, scratch and review paths")
  let parsed ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile file))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program (some parsed.writtenImports.toList))
  unless entry.nodes.size == 447 do throw (IO.userError "wrong bundle")
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let s ← IO.ofExcept (GraphState.init [.ecmascript] "entry.mjs" input)
  let json ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile request))
  let [.batch moves imports .checked] ← IO.ofExcept (Operation.parseLog json) |
    throw (IO.userError "expected one checked batch")
  let a ← IO.ofExcept ((s.inspectBatch [] moves imports .checked false).mapError (·.reason))
  unless a.program.modules.length == 3 do throw (IO.userError "expected three modules")
  for (name, rows, imports) in owners do
    let some m := a.program.find name | throw (IO.userError s!"missing {name}")
    let expected := imports.map fun (file, names) => (file, names.map fun n => (n, n))
    let actual := m.imports.map fun i => (i.source, i.names)
    unless m.body.map Prod.fst == rows && actual == expected do
      throw (IO.userError s!"wrong rows or imports in {name}: {actual}")
  let exports := fun (p : CoreJS.Program) => (p.find "entry.mjs").map (·.exports)
  unless exports a.program == exports s.before do throw (IO.userError "changed public export aliases")
  let parts ← IO.ofExcept (ScalarTree.outputParts (PreparedReadback.view s a.parts))
  let dir : System.FilePath := root
  let out := dir / "published"
  let result ← certifyOutput (α := Unit) parts out (dir / "work") fun tree => do
    let _ ← IO.ofExcept (PreparedReadback.check input s a.parts a.program tree)
    -- Save only test evidence. A successful round trip cannot authorize promotion.
    for (name, _, _) in owners do
      IO.FS.writeBinFile (System.FilePath.mk review / name) (← IO.FS.readBinFile (tree.directory / name))
    return .error "inspection only"
  let .error "inspection only" := result | throw (IO.userError "unexpected promotion")
  if ← out.pathExists then throw (IO.userError "published unverified split")

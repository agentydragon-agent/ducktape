module

import Operations.Graph
import Operations.MachineOuterRows
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations
open EsmSplit.Approaches.Operations.MachineOuter

/-- A parsed source can contain a valid function body and a nested callee
expression. The decoder preserves both; the outer proof intentionally has no
body-provenance premise with which to certify that indirect call. -/
private def decodedIndirectCallBoundary : IO Unit := do
  let source := "function id(x) { return x; } export const result = id(id)(5);"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let some (_, decoded, _) := input.files[0]?
    | throw (IO.userError "decoded graph lost its source module")
  let some (_, .funDecl function) := decoded.body.find? fun (_, stmt) =>
      match stmt with
      | .funDecl function => function.name == "id"
      | _ => false
    | throw (IO.userError "decoder lost the parsed function declaration")
  unless function.body matches [.ret (.var _)] do
    throw (IO.userError "decoder changed the simple function body")
  let some (_, stmt) := decoded.body.find? fun (_, stmt) =>
      match stmt with
      | .decl .const "result" (.call ..) => true
      | _ => false
    | throw (IO.userError "decoder lost the parsed indirect call")
  unless MachineOuter.supported stmt == false do
    throw (IO.userError "outer-call proof accepted an indirect callee without body evidence")

/-- The parser-backed operations path refuses module suspension while still
accepting suspension inside a function, where the machine models it. -/
private def decodedAwaitBoundary : IO Unit := do
  let topLevel ← IO.ofExcept (NativeJs.resolveSource "await 0;")
  let topLevelFile ← IO.ofExcept (GraphModule.fromAST "entry.mjs" topLevel.program)
  match ({} : GraphInput).push topLevelFile with
  | .error _ => pure ()
  | .ok _ => throw (IO.userError "decoder admitted top-level await into a graph")
  let nested ← IO.ofExcept (NativeJs.resolveSource "async function wait() { await 0; }")
  let nestedFile ← IO.ofExcept (GraphModule.fromAST "entry.mjs" nested.program)
  match ({} : GraphInput).push nestedFile with
  | .error _ => throw (IO.userError "decoder refused await inside an async function")
  | .ok _ => pure ()

public def main : IO Unit := do
  decodedIndirectCallBoundary
  decodedAwaitBoundary

module

import Operations.Graph
import NativeJs.Input

open CoreJS EsmSplit.Approaches.Operations

private def library := "library.mjs"
private def left := "left.mjs"
private def right := "right.mjs"

private def add (input : GraphInput) (name text : String) : Except String GraphInput := do
  let parsed ← NativeJs.resolveSource text
  input.push (← GraphModule.fromAST name parsed.program (some parsed.writtenImports.toList))

/-- The entry sees the same interface in every case. The helper reading hidden
needs a back edge to the original library; it must not add a public cell there.
Reversing the siblings independently changes which unbound read throws first. -/
private def fixture (exportHidden : Bool) : Except String GraphState := do
  let input ← add {} "entry.mjs" "import {result} from './library.mjs'; export {result};"
  let visibility := if exportHidden then "export " else ""
  let input ← add input library ("const a = missingA; const b = missingB; " ++ visibility ++
    "const hidden = 1; export function read() { return hidden; } export const result = a + b;")
  (GraphState.init [] "entry.mjs" input).mapError toString

private def moves : List MoveOperation :=
  [⟨library, left, [0,3], .declared [library]⟩, ⟨library, right, [1], .declared []⟩]

private def exercise (inspect : Bool)
    (verdict : GraphState → List (String × List String) → Except Refusal Unit) : IO Unit := do
  for exportHidden in [true, false] do
    let state ← IO.ofExcept (fixture exportHidden)
    for reversed in [false, true] do
      let requests := [(library, if reversed then [right, left] else [left, right])]
      match verdict state requests with
      | .ok () =>
        unless exportHidden && !reversed do throw (IO.userError "unsafe batch accepted")
      | .error why =>
        let context := s!"exportHidden={exportHidden} reversed={reversed}: {why.reason}"
        if !exportHidden && (inspect || !reversed) then
          unless why.reason.contains library && why.reason.contains "extra 1" && why.reason.contains "hidden" do
            throw (IO.userError context)
        else unless reversed && why.scheduleFailure.isSome do throw (IO.userError context)

public def main : IO Unit :=
  exercise false fun state requests => (state.apply (.batch moves requests .checked) []).map fun _ => ()

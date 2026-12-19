module

import Operations.AlignedScalarRows
import Operations.AttemptObservation
import Operations.BatchSelection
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

private def checkExportRefusal (why : Refusal) : IO Unit := do
  unless why.scheduleFailure.isNone && why.reason.contains library &&
      why.reason.contains "extra 1" && why.reason.contains "hidden" do
    throw (IO.userError s!"expected the extra library export: {why.reason}")

/-- This probe observes actual linked source/target order. Its boolean is
diagnostic only, including when the ordinary motion checker refuses. -/
private def observe (s : GraphState) (ms : List MoveOperation)
    (requests : List (String × List String)) (order : BatchOrder) :=
  AttemptObservation.observe s [] ms requests order false fun pair =>
    match AlignedScalarRows.source pair with
    | a :: b :: _ => decide ((AlignedScalarRows.target pair).idxOf a < (AlignedScalarRows.target pair).idxOf b)
    | _ => false

private def orderGuard : IO Unit := do
  let entry := "counter-entry.mjs"
  let input ← IO.ofExcept (add {} entry
    "const seed = 7; export let count = seed; export function bump() { return ++count; }")
  let s ← IO.ofExcept (GraphState.init [] entry input)
  let ms : List MoveOperation := [⟨entry, "producer.mjs", [1,2], .exact []⟩]
  let row := observe s ms [] .preserve
  let .error selected := s.apply (.batch ms [] .preserve) [] | throw (IO.userError "unexpected winner")
  let (.error first, .error hidden) := (row.ordinary, row.inspected)
    | throw (IO.userError "expected order guard before pair exposure")
  unless first.reason == "phases change startup order at position 0: expected counter-entry.mjs unit 0, found counter-entry.mjs unit 1" &&
      selected.reason == first.reason && hidden.reason == first.reason && first.scheduleFailure.isNone do
    throw (IO.userError first.reason)

  let declared := [(entry, ["producer.mjs"])]
  let row := observe s ms declared .preserve
  let .error selected := s.apply (.batch ms declared .preserve) [] | throw (IO.userError "unexpected plan")
  let (.error first, .error hidden) := (row.ordinary, row.inspected)
    | throw (IO.userError "expected inference refusal before order check")
  unless first.reason == "inference needs one source and no declared import lists" &&
      first.reason == selected.reason && first.reason == hidden.reason do throw (IO.userError first.reason)

public def main : IO Unit := do
  orderGuard
  for exportHidden in [true, false] do
    let state ← IO.ofExcept (fixture exportHidden)
    for reversed in [false, true] do
      let requests := [(library, if reversed then [right, left] else [left, right])]
      let selected := state.apply (.batch moves requests .checked) []
      let row := observe state moves requests .checked
      match exportHidden, reversed, selected, row.ordinary, row.inspected with
      | true, false, .ok next, .ok .allOutcomes, .ok true =>
        match h : state.inspectBatch [] moves requests .checked false with
        | .ok a =>
          match full : a.resume.get with
          | .ok .allOutcomes =>
            have _plainWinner := BatchSelection.plain_full h full
            pure ()
          | _ => throw (IO.userError "wrong plain strength")
        | _ => throw (IO.userError "plain pair disappeared")
        unless next.layout.strength == .allOutcomes do throw (IO.userError "wrong selected strength")
      | true, true, .error motion, .error first, .ok false =>
        unless first.scheduleFailure.isSome && first.reason == motion.reason do
          throw (IO.userError first.reason)
      | false, false, .error selectedWhy, .error first, .error extra =>
        checkExportRefusal first
        checkExportRefusal extra
        unless first.reason == selectedWhy.reason && extra.reason == first.reason do
          throw (IO.userError selectedWhy.reason)
      | false, true, .error motion, .error first, .error extra =>
        unless first.scheduleFailure.isSome && first.reason == motion.reason do
          throw (IO.userError first.reason)
        checkExportRefusal extra
        IO.println s!"mixed refusal: ordinary={first.reason}; inspection={extra.reason}"
      | _, _, _, _, _ => throw (IO.userError s!"unexpected verdict: exportHidden={exportHidden}, reversed={reversed}")

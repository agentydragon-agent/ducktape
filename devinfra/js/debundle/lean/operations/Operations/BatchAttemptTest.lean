module

import Operations.BatchWinnerTestSupport
import Operations.Graph
import EsmSplit.CoreJS.SyntaxMatch
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def entry := "entry.mjs"
private def moves : List MoveOperation :=
  [⟨entry, "a.mjs", [0], .declared []⟩, ⟨entry, "b.mjs", [1], .declared []⟩]

/-- Once the last read of first moves into alias, plain reaches first via
alias *after* second. Retaining the entry's bare first request restores it. -/
private def competing : IO Unit := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource
    "const first=missingA; const second=missingB; const alias=first; export const pair=[second,alias];")
  let input ← IO.ofExcept (({} : GraphInput).push (← IO.ofExcept (GraphModule.fromAST entry parsed.program)))
  let initial ← IO.ofExcept (GraphState.init [] entry input)
  let move := fun file ordinal imports => (⟨entry, file, [ordinal], .exact imports⟩ : MoveOperation)
  let first ← IO.ofExcept ((initial.apply (.move (move "first.mjs" 0 [])) []).mapError (·.reason))
  let state ← IO.ofExcept ((first.apply (.move (move "second.mjs" 1 [])) []).mapError (·.reason))
  let moves := [move "alias.mjs" 2 ["first.mjs"]]
  let plain ← BatchWinnerTestSupport.inspect state moves [] .checked false
  let kept ← BatchWinnerTestSupport.inspect state moves [] .checked true
  let .error refused := plain.val.resume.get | throw (IO.userError "plain did not refuse")
  unless refused.scheduleFailure.isSome && plain.val.program.evalOrder != kept.val.program.evalOrder do
    throw (IO.userError s!"expected a schedule refusal and a distinct retry order: {refused.reason}")
  let .ok (true, strength) := BatchWinnerTestSupport.winner plain.val.resume.get (some kept.val.resume.get)
    | throw (IO.userError "retention did not win")
  let actual ← IO.ofExcept ((state.apply (.batch moves []) []).mapError (·.reason))
  unless strength == actual.layout.strength &&
      (SyntaxMatch.programEq actual.layout.installed kept.val.candidate).isSome &&
      (SyntaxMatch.programEq actual.layout.installed plain.val.candidate).isNone do
    throw (IO.userError "actual installation is not the retained winner")

  -- Inference does not offer a retained retry. Keep the production refusal
  -- from the fixed plain attempt when the proposed phase changes unit order.
  let phases := [move "early.mjs" 1 []]
  let .error failed := initial.batchVerdict [] phases [] .preserve false |
    throw (IO.userError "wrong phase order passed")
  let .error actual := initial.apply (.batch phases [] .preserve) [] |
    throw (IO.userError "preserve repaired a mismatched phase order")
  unless failed.reason.contains "phases change startup order" && actual.reason == failed.reason &&
      actual.retainedFailure.isNone do throw (IO.userError actual.reason)

public def main : IO Unit := do
  competing
  let parsed ← IO.ofExcept (NativeJs.resolveSource
    "const a = missingA; const b = missingB; export const sum = a + b;")
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let state ← IO.ofExcept (GraphState.init [] entry input)
  -- Changing only the two requests changes which unbound read can throw first.
  for reversed in [false, true] do
    let names := if reversed then ["b.mjs", "a.mjs"] else ["a.mjs", "b.mjs"]
    let imports := [(entry, names)]
    match h : state.inspectBatch [] moves imports .checked false with
    | .error why => throw (IO.userError why.reason)
    | .ok attempt =>
      have ⟨_installed, _placed, _same⟩ := GraphState.inspectBatch_checked h
      let some root := attempt.candidate.find entry | throw (IO.userError "missing entry")
      unless (root.imports.map (·.source)).eraseDups == names do
        throw (IO.userError "inspected the wrong requests")
      let old := state.apply (.batch moves imports) []
      match reversed, attempt.resume.get, old with
      | false, .ok strength, .ok next =>
        unless strength == next.layout.strength &&
            (SyntaxMatch.programEq attempt.candidate next.layout.installed).isSome do
          throw (IO.userError "accepted a different installation")
      | true, .error why, .error refused =>
        unless why.scheduleFailure.isSome && why.reason == refused.reason do
          throw (IO.userError s!"unexpected refusal: {why.reason}")
      | _, _, _ => throw (IO.userError "wrong motion verdict")
  let .error why := state.inspectBatch [] moves [(entry, [])] .checked false
    | throw (IO.userError "repaired an explicit empty request list")
  unless why.reason == "entry.mjs: imports: missing a.mjs (read by units [2])" do
    throw (IO.userError why.reason)

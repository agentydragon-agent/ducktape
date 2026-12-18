module

import Operations.BatchSelection
import EsmSplit.CoreJS.SyntaxMatch
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def entry := "entry.mjs"
private def moves : List MoveOperation :=
  [⟨entry, "a.mjs", [0], .declared []⟩, ⟨entry, "b.mjs", [1], .declared []⟩]

/-- Moving the last read of first into alias makes plain reach first after
second. Only retention restores the order of the two potentially abrupt reads. -/
private def retainedWin : IO Unit := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource
    "const first=missingA; const second=missingB; const alias=first; export const pair=[second,alias];")
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let initial ← IO.ofExcept (GraphState.init [] entry input)
  let move := fun file ordinal imports => (⟨entry, file, [ordinal], .exact imports⟩ : MoveOperation)
  let first ← IO.ofExcept ((initial.apply (.move (move "first.mjs" 0 [])) []).mapError (·.reason))
  let state ← IO.ofExcept ((first.apply (.move (move "second.mjs" 1 [])) []).mapError (·.reason))
  let moves := [move "alias.mjs" 2 ["first.mjs"]]
  let inspect := fun flag => IO.ofExcept ((state.inspectBatch [] moves [] .checked flag).mapError (·.reason))
  let plain ← inspect false
  let kept ← inspect true
  let .error why := plain.resume.get | throw (IO.userError "plain unexpectedly accepted")
  let .ok strength := kept.resume.get | throw (IO.userError "retained plan refused")
  unless why.scheduleFailure.isSome && plain.program.evalOrder != kept.program.evalOrder do
    throw (IO.userError "expected a schedule refusal and distinct orders")
  match applied : state.apply (.batch moves []) [] with
  | .error err => throw (IO.userError err.reason)
  | .ok next =>
    have _picked := BatchSelection.accepted_iff.mp applied
    unless strength == next.layout.strength && (SyntaxMatch.programEq kept.candidate next.layout.installed).isSome &&
        (SyntaxMatch.programEq plain.candidate next.layout.installed).isNone do
      throw (IO.userError "ordinary batch did not install the retained program")

  let phases := [move "early.mjs" 1 []]
  let .error fixed := initial.batchVerdict [] phases [] .preserve false |
    throw (IO.userError "expected an order refusal")
  match h : initial.apply (.batch phases [] .preserve) [] with
  | .ok _ => throw (IO.userError "preserve unexpectedly accepted")
  | .error err =>
    have _picked := BatchSelection.refused_iff.mpr h
    unless fixed.reason.contains "phases change startup order" && err.fields == fixed.fields &&
        err.retainedFailure.isNone do throw (IO.userError err.reason)

public def main : IO Unit := do
  retainedWin
  let parsed ← IO.ofExcept (NativeJs.resolveSource
    "const a = missingA; const b = missingB; export const sum = a + b;")
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let state ← IO.ofExcept (GraphState.init [] entry input)
  -- Changing only the two requests changes which unbound read can throw first.
  for reversed in [false, true] do
    let names := if reversed then ["b.mjs", "a.mjs"] else ["a.mjs", "b.mjs"]
    -- The last declaration replaces the empty one, even on a motion refusal.
    let imports := [(entry, []), (entry, names)]
    match h : state.inspectBatch [] moves imports .checked false with
    | .error why => throw (IO.userError why.reason)
    | .ok attempt =>
      have ⟨_installed, _placed, _same⟩ := GraphState.inspectBatch_checked h
      have ⟨_program, _origin⟩ := GraphState.inspectBatch_parts h
      let [part] := attempt.parts.toList | throw (IO.userError "expected one source file")
      unless part.file.name == entry && part.declared[entry]? == some names do
        throw (IO.userError "lost the source or its effective declaration")
      for move in moves do
        let some owner := part.modules.find? (·.name == move.target)
          | throw (IO.userError s!"missing owner {move.target}")
        unless owner.body.map Prod.fst == move.units && part.declared[move.target]? == some [] do
          throw (IO.userError s!"wrong units or imports for {move.target}")
      let some root := attempt.candidate.find entry | throw (IO.userError "missing entry")
      unless (root.imports.map (·.source)).eraseDups == names do
        throw (IO.userError "inspected the wrong requests")
      let .ok kept := state.inspectBatch [] moves imports .checked true
        | throw (IO.userError "retained plan did not settle")
      unless attempt.program.evalOrder == kept.program.evalOrder do
        throw (IO.userError "expected equal evaluation orders")
      match full : attempt.resume.get with
      | .ok .allOutcomes =>
        have _winner := BatchSelection.plain_full h full
        pure ()
      | _ => if !reversed then throw (IO.userError "expected plain all-outcomes success")
      let old := state.apply (.batch moves imports) []
      -- Link and call the ordinary test library. An indistinguishable
      -- second success must not change the plain winner.
      if !reversed then
        let .ok (false, _) := BatchSelection.tagged old (fun _ => some old) (fun a _ => a)
          | throw (IO.userError "expected the plain branch")
      match reversed, attempt.resume.get, old with
      | false, .ok strength, .ok next =>
        unless strength == next.layout.strength &&
            (SyntaxMatch.programEq attempt.candidate next.layout.installed).isSome do
          throw (IO.userError "accepted a different installation")
      | true, .error why, .error refused =>
        unless why.scheduleFailure.isSome && why.fields == refused.fields && refused.retainedFailure.isNone do
          throw (IO.userError s!"unexpected refusal: {why.reason}")
      | _, _, _ => throw (IO.userError "wrong motion verdict")
  let .error why := state.inspectBatch [] moves [(entry, ["a.mjs", "b.mjs"]), (entry, [])] .checked false
    | throw (IO.userError "repaired an explicit empty request list")
  unless why.reason == "entry.mjs: imports: missing a.mjs (read by units [2])" do
    throw (IO.userError why.reason)

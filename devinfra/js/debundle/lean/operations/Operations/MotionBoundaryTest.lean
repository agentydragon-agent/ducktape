module

import Operations.MixedBatchFixture

open CoreJS EsmSplit.Approaches.Operations
open MixedBatchFixture

private def motionReason :=
  "move changes executable source order: cannot exchange units 2 and 3; " ++
  "unit 3 may throw ahead of units it follows in the source, including unit 2 " ++
  "(unit 2 in `library.mjs` at 0, then in `left.mjs` at 1; " ++
  "unit 3 in `library.mjs` at 1, then in `right.mjs` at 0; " ++
  "module evaluation order [`library.mjs`, `entry.mjs`], then [`right.mjs`, `left.mjs`, `library.mjs`, `entry.mjs`])"

private def exportReason :=
  "library.mjs: entry exports resolve to different linked cells; " ++
  "extra 1: \"hidden\" (candidate cell @5.0); missing 0; retargeted 0"

private def earlyRefusals : IO Unit := do
  let s ← IO.ofExcept earlyState
  for declared in [false, true] do
    let rows := if declared then [("counter-entry.mjs", ["producer.mjs"])] else []
    let .error why := s.observeBeforeMotion [] earlyMoves rows .preserve
      | throw (IO.userError "early refusal exposed a pair")
    let expected := if declared then
      "phases change startup order at position 0: expected counter-entry.mjs unit 0, found counter-entry.mjs unit 1"
      else "phase 1: counter-entry.mjs: missing declared imports"
    unless why.reason == expected && why.scheduleFailure.isNone do throw (IO.userError why.reason)

/-- Both children select from the same original file. The second sees the
first child's updated owner, but an original ordinal from the entry is stale. -/
private def forward : IO Unit := do
  let entry := "forward.mjs"
  let pair := "pair.mjs"
  let last := "last.mjs"
  let input ← IO.ofExcept (add {} entry "export const a = 1; export const b = 2; export const c = 3;")
  let s ← IO.ofExcept (GraphState.init [] entry input)
  let make : MoveOperation := ⟨entry, pair, [0,2], .declared []⟩
  let take : MoveOperation := ⟨pair, last, [2], .declared []⟩
  let rows := [(entry, [last, pair])]
  let .error empty := s.apply (.batch [] [(entry, [])] .preserve) [] | throw (IO.userError "accepted an empty phase batch")
  unless empty.reason == "expected at least one startup phase" do throw (IO.userError empty.reason)
  let next ← IO.ofExcept ((s.apply (.batch [make, take] rows) []).mapError (·.reason))
  let final := next.checked.program
  unless (final.find entry).map (fun m => (m.imports.map (·.source)).eraseDups) == some [last, pair] &&
      (final.find pair).map (fun m => m.body.map Prod.fst) == some [0] &&
      (final.find last).map (fun m => m.body.map Prod.fst) == some [2] do
    throw (IO.userError "lost the forwarded ordinal or the authored request order")
  for (bad, reason) in [({take with units := [1]}, "source unit 1 belongs to"),
      ({take with importOrder := .exact []}, "last.mjs: missing declared imports")] do
    let .error why := s.apply (.batch [make, bad] rows) [] | throw (IO.userError "accepted invalid second move")
    unless why.implicated == some [2] && why.reason.contains reason do throw (IO.userError why.reason)

public def main : IO Unit := do
  earlyRefusals
  forward
  for exportHidden in [true, false] do
    let state ← IO.ofExcept (fixture exportHidden)
    for reversed in [false, true] do
      let requests := [(library, if reversed then [right, left] else [left, right])]
      let a ← IO.ofExcept ((state.observeBeforeMotion [] moves requests .checked).mapError (·.reason))
      let src ← IO.ofExcept (EntryExports.resolve library a.pair.before.linked)
      let dst ← IO.ofExcept (EntryExports.resolve library a.pair.after.linked)
      unless (src.lookup "hidden").isSome == exportHidden && (dst.lookup "hidden").isSome do
        throw (IO.userError "wrong library exports")
      -- Reversing the reads wins diagnostic priority even when the same
      -- linked candidate also added a public cell.
      match reversed, exportHidden, a.resume.get with
      | false, true, .ok .allOutcomes => pure ()
      | false, false, .error why =>
        unless why.scheduleFailure.isNone && why.reason == exportReason do
          throw (IO.userError why.reason)
      | true, _, .error why =>
        unless why.scheduleFailure.isSome && why.reason == motionReason do
          throw (IO.userError why.reason)
      | _, _, _ => throw (IO.userError s!"unexpected verdict: {exportHidden}, {reversed}")

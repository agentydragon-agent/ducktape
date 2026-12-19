module

import Operations.CommonEntry
import Operations.MixedBatchFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations
open MixedBatchFixture

/-- One supplied plan flag. The thunk resumes the same preparation, as proved
by observeBeforeMotion_erase. Inspecting exported cells here is diagnostic;
the motion certificate's layout alone does not preserve other modules' exports. -/
private def reached (s : GraphState) (exportHidden reversed retain : Bool) : IO Unit := do
  let requests := [(library, if reversed then [right, left] else [left, right])]
  let a ← IO.ofExcept ((s.observeBeforeMotion [] moves requests .checked retain).mapError (·.reason))
  let src ← IO.ofExcept (EntryExports.resolve library a.pair.before.linked)
  let dst ← IO.ofExcept (EntryExports.resolve library a.pair.after.linked)
  unless (src.lookup "hidden").isSome == exportHidden && (dst.lookup "hidden").isSome do
    throw (IO.userError "wrong original module exports at the motion boundary")
  let original := a.resume.get
  let common := (CommonValidator.check a.pair).map fun r =>
    have _layout := (r.exactLayout s.promises).allOutcomes
    have _checkpoint := r.checkpoint
    Strength.allOutcomes
  let showResult := fun (e : Except String Strength) => match e with
    | .ok x => x.label
    | .error why => why
  IO.println s!"publicHidden={exportHidden} reversed={reversed} retain={retain} ordinary={showResult (original.mapError (·.reason))} common={showResult common}"
  match original with
  | .error why =>
    if reversed then
      unless why.scheduleFailure.isSome && why.reason.contains "cannot exchange units 2 and 3" do
        throw (IO.userError why.reason)
    else unless !exportHidden && why.scheduleFailure.isNone && why.reason.contains "extra 1" &&
          why.reason.contains "hidden" do throw (IO.userError why.reason)
  | .ok strength => unless exportHidden && !reversed && strength == .allOutcomes do
      throw (IO.userError "unexpected ordinary success")
  match reversed, common with
  | false, .ok .allOutcomes | true, .error "conflicting schedule" => pure ()
  | _, _ => throw (IO.userError s!"unexpected common result: {showResult common}")

private def early (s : GraphState) (declared retain : Bool) : IO Unit := do
  let rows := if declared then [("counter-entry.mjs", ["producer.mjs"])] else []
  match s.observeBeforeMotion [] earlyMoves rows .preserve retain with
  | .error why =>
    let expected := if declared then "inference needs one source and no declared import lists"
      else "phases change startup order at position 0: expected counter-entry.mjs unit 0, found counter-entry.mjs unit 1"
    unless why.scheduleFailure.isNone && why.reason == expected do throw (IO.userError why.reason)
    IO.println s!"declared={declared} retain={retain} pair=unavailable first={why.reason}"
  | .ok _ => throw (IO.userError "early refusal exposed a linked pair")

public def main : IO Unit := do
  let s ← IO.ofExcept earlyState
  for declared in [true, false] do
    for retain in [false, true] do early s declared retain
  let mut errors := #[]
  for exportHidden in [true, false] do
    let state ← IO.ofExcept (fixture exportHidden)
    for reversed in [false, true] do
      for retain in [false, true] do
        try reached state exportHidden reversed retain
        catch e => errors := errors.push s!"publicHidden={exportHidden} reversed={reversed} retain={retain}: {e}"
  unless errors.isEmpty do throw (IO.userError (String.intercalate "\n" errors.toList))

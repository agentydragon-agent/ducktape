module

import Operations.GraphRealization
import Operations.SelectorReadback
import EsmSplit.CoreJS.SyntaxMatch
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import NativeJs.Input

namespace EsmSplit.Approaches.Operations.GraphRealization

open ModuleFiles

private def add (input : GraphInput) (name text : String) : Except String GraphInput := do
  let parsed ← NativeJs.resolveSource text
  input.push (← GraphModule.fromAST name parsed.program)

private def entry := "entry.mjs"
private def library := "library.mjs"
private def pair := "pair.mjs"
private def last := "last.mjs"

private def inputGraph : Except String GraphInput := do
  let input ← add {} entry "import { answer } from './library.mjs'; export const result = answer;"
  add input library
    "const a = 7; const b = 7; const c = 7; function tag(strings) { return 1; } export const answer = a + b + c + tag`x`;"

private def first : Operation := .move ⟨library, pair, [0, 2], .exact []⟩
private def renameScalar : Operation := .rename ⟨pair, "c", "forwarded"⟩
private def forward (ordinal : Nat) : Operation := .move ⟨pair, last, [ordinal], .exact []⟩

/-- Use the CLI staging gate even when the printer is supplied a different
accepted graph from the one whose publication was requested. -/
private def publish (root : System.FilePath) (name : String) (input : GraphInput)
    (initial author expected : GraphState) :
    IO (Except String (Σ tree : Readback, PLift (Checked input initial expected tree))) := do
  let parts ← author.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  stage input initial expected parts (root / name) (root / "work")

private def selectorTest (root : System.FilePath) (input : GraphInput) (initial : GraphState)
    (start : GraphState.init [] entry input = .ok initial) : IO Unit := do
  let select (ordinal : Nat) : Resolved.Step :=
    { moves := [{ id := 1, chunk := "main", owner := "pair", operation := ⟨library, pair, [ordinal], .declared []⟩,
                  members := [], derived := [], authored := false }], imports := [] }
  let execute (ordinal : Nat) := SelectorReadback.execute initial [] false [select ordinal]
  let (requested, _) ← IO.ofExcept ((execute 0).mapError toString)
  let (redirected, _) ← IO.ofExcept ((execute 1).mapError toString)
  let ops := SelectorReadback.operations false requested.steps.toList
  let other := SelectorReadback.operations false redirected.steps.toList
  -- Both accepted batches publish on their own. Only the original
  -- ordinal differs; both declarations have the same initializer.
  let names := SelectorReadback.unchanged requested.state (fun file => RenameFacts.ofNodes file.nodes) {}
  let ⟨agree⟩ ← IO.ofExcept (SelectorReadback.check requested.moves ops names.state)
  let ⟨_, evidence⟩ ← IO.ofExcept (← publish root "requested" input initial names.state names.state)
  have _published := SelectorReadback.published start requested names agree evidence.down
  let _ ← IO.ofExcept (SelectorReadback.check redirected.moves other redirected.state)
  let ⟨otherTree, _⟩ ← IO.ofExcept (← publish root "redirected" input initial redirected.state redirected.state)
  -- Even after the other split passes its own staged ESTree comparison,
  -- its physical readback cannot witness the requested selection.
  if (check input initial names.state otherTree).isOk then
    throw (IO.userError "accepted another selector's physical readback")
  if (SelectorReadback.check requested.moves other redirected.state).isOk ||
      (SelectorReadback.check requested.moves ops redirected.state).isOk then
    throw (IO.userError "accepted a redirected selector batch or final graph")
  let wrong ← publish root "wrong-selection" input initial redirected.state names.state
  if wrong.isOk || (← (root / "wrong-selection").pathExists) then
    throw (IO.userError "promoted a different same-sized selector output")

private def test (root : System.FilePath) : IO Unit := do
  let input ← IO.ofExcept inputGraph
  match start : GraphState.init [] entry input with
  | .error why => throw (IO.userError why)
  | .ok initial =>
    selectorTest root input initial start
    let ops := [first, renameScalar, forward 2]
    let step := leveled (fun s : GraphState => s.layout.strength) (·.apply · [])
    match runLog step (initial, #[]) ops false with
    | .error why => throw (IO.userError (toString why))
    | .ok strict =>
      let final := strict.final.1
      let ⟨tree, checked⟩ ← IO.ofExcept (← publish root "strict" input initial final final)
      have result : Realized input initial final ops tree :=
        Checked.realized (existing := []) strict start checked.down
      have _installed := result.installed
      let decoded ← IO.ofExcept (decode input final tree)
      let installed ← IO.ofExcept (CoreJS.LinkedInput.installTemplates decoded final.templates)
      unless installed.modules.length == decoded.modules.length + 1 do
        throw (IO.userError "reinstallation did not add the live template provider")
      let expected ← IO.ofExcept (CoreJS.LinkedInput.installTemplates decoded initial.templates)
      unless (CoreJS.SyntaxMatch.programEq installed expected).isSome &&
          (CoreJS.SyntaxMatch.programEq installed final.layout.installed).isSome do
        throw (IO.userError "reinstallation lost the original registered sites or checked layout")
      -- Preserve every binding, ordinal, site count and cooked string.
      -- A registry differing only in raw strings must not match.
      let changed := final.templates.map fun site => { site with
        quasis := site.quasis.map fun q => { q with raw := q.raw ++ "!" } }
      let wrong ← IO.ofExcept (CoreJS.LinkedInput.installTemplates decoded changed)
      if (CoreJS.SyntaxMatch.programEq wrong final.layout.installed).isSome then
        throw (IO.userError "a different same-sized registry matched the installed layout")
      let swapped := { final with templates := changed }
      let .error _ ← publish root "swapped-registry" input initial final swapped |
        throw (IO.userError "published a graph with a substituted template registry")
      if ← (root / "swapped-registry").pathExists then
        throw (IO.userError "registry mismatch did not prevent promotion")
      let text ← IO.FS.readFile (root / "strict" / last)
      unless text.contains "forwarded" do throw (IO.userError "missing private rename in last.mjs")
      let some file := tree.files.get? last | throw (IO.userError "missing output file last.mjs")
      let physical ← IO.ofExcept (ESTreeUnits.nodes file)
      let logical ← IO.ofExcept (ESTreeUnits.nodes (restore final last file))
      -- The entry consumes two IDs. Library ordinal 2 is graph ID 4,
      -- executable rank 0 and physical slot 0 in last.mjs.
      let site ← IO.ofExcept (locate initial final last physical logical
        (CoreJS.LinkedInput.executableSlots physical) 4 0)
      unless site.val.source == library && site.val.ordinal.toNat == 2 && site.val.slot == 0 do
        throw (IO.userError "wrong original or physical coordinate")
      let retained := [first, forward 1, renameScalar, forward 2]
      let log ← IO.ofExcept ((runLog step (initial, #[]) retained true).mapError toString)
      let kept := log.final.1
      unless log.refused.map (·.operation) == [2] do throw (IO.userError "wrong retained log")
      let ⟨_, evidence⟩ ← IO.ofExcept (← publish root "kept" input initial kept kept)
      have _realized := Checked.realized (existing := []) log start evidence.down
      -- Same filenames and equal-valued declarations, but the other
      -- declaration is forwarded. This is valid under its own accepted log.
      let other ← IO.ofExcept ((applyAll (·.apply · []) initial
        [first, renameScalar, forward 0]).mapError toString)
      let _ ← IO.ofExcept (← publish root "other" input initial other other)
      let rejected ← publish root "wrong-owner" input initial other final
      if rejected.isOk || (← (root / "wrong-owner").pathExists) then
        throw (IO.userError "published an equal-valued declaration under the wrong owner")
      -- Same IDs, owners and restored CoreJS, but the accepted rename was
      -- silently dropped. Require failure at the physical spelling check.
      let unrenamed ← IO.ofExcept ((applyAll (·.apply · []) initial [first, forward 2]).mapError toString)
      let _ ← IO.ofExcept (← publish root "unrenamed" input initial unrenamed unrenamed)
      let .error why ← publish root "stale-spelling" input initial unrenamed final |
        throw (IO.userError "published an unrenamed tree for a renamed log")
      unless why.contains "requested display" && !(← (root / "stale-spelling").pathExists) do
        throw (IO.userError s!"expected a display refusal before promotion, got {why}")

end EsmSplit.Approaches.Operations.GraphRealization

public def main : IO Unit :=
  IO.FS.withTempDir EsmSplit.Approaches.Operations.GraphRealization.test

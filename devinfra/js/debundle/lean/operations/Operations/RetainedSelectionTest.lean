module

import Operations.BatchSelection
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def check (blocked : Bool) : IO Unit := do
  let entry := "entry.mjs"
  let source := if blocked then
    "const table = new WeakMap([]); const key = new WeakMap([]); const barrier = new WeakMap([]); const alias = (new WeakMap([]), table); export const pair = [key, alias, barrier];"
    else "const table = new WeakMap([]); const key = { id: 7 }; const alias = table; export const pair = [key, alias];"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let start ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let table ← IO.ofExcept ((start.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  let moves : List MoveOperation := [⟨entry, "alias.mjs", [if blocked then 3 else 2], .exact ["table.mjs"]⟩]
  let p ← IO.ofExcept ((s.inspectBatch [] moves [] .checked false).mapError (·.reason))
  let k ← IO.ofExcept ((s.inspectBatch [] moves [] .checked true).mapError (·.reason))
  unless BatchSelection.retryGate .checked p k do throw (IO.userError "expected a changed evaluation order")
  -- No call to apply for the batch: inspected_decision identifies its actual result.
  match blocked, p.resume.get, k.resume.get, BatchSelection.decision .checked p k with
  | false, .ok .upToStop, .ok .allOutcomes, .ok (true, .allOutcomes) => pure ()
  | true, .error plain, .error kept, .error both =>
    unless plain.scheduleFailure.isSome && kept.scheduleFailure.isSome &&
        both.reason == plain.reason && (both.retainedFailure.map (·.reason)) == some kept.reason do
      throw (IO.userError "lost a motion refusal")
  | _, _, _, _ => throw (IO.userError s!"unexpected selection (blocked={blocked})")

public def main : IO Unit := do
  check false
  check true

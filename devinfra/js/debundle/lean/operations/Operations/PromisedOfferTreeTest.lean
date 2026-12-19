module

import Operations.PromisedOfferTree
import Operations.OfferTreeFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection OfferTree

/-- Append a real write in the common tail. It invalidates the descriptor
read even for an earlier candidate prefix; the contract is filtered from
the entire linked source, not from just the two crossing rows. -/
private def withWrite : IO (GraphState × Batch) := do
  let entry := "entry.mjs"
  let parsed ← IO.ofExcept (NativeJs.resolveSource
    "const table = Object.defineProperty; const key = true; const alias = table; export const pair = [key, alias]; Object.defineProperty = null;")
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let start ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let t ← IO.ofExcept ((start.apply (.move ⟨entry,"table.mjs",[0],.exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((t.apply (.move ⟨entry,"key.mjs",[1],.exact []⟩) []).mapError (·.reason))
  return (s, ⟨[], [⟨entry,"alias.mjs",[2],.exact ["table.mjs"]⟩], [], .checked⟩)

private def exercise (s : GraphState) (b : Batch) (label : String) (reduced : Bool)
    (expectedKept : Bool) : IO Unit := do
  let tree := buildWith s b (promised s)
  let .ready plain _ := tree | throw (IO.userError "no plain plan")
  let some ps := plain.effective.get | throw (IO.userError "no plain link")
  unless s.promises == [.ecmascript] && (ps != s.promises) == reduced do
    throw (IO.userError s!"{label}: effective contract")
  if reduced then
    let ref := HostRef.property IntrinsicName.object "defineProperty"
    unless ps == (HostPromise.withoutReads [ref] s.promises).1 do
      throw (IO.userError "unexpected reduction beyond the overwritten descriptor")
    -- Control on the very same plain pair: using the unfiltered graph contract
    -- would accept the crossing that the effective checker must refuse.
    let a ← IO.ofExcept ((s.observeBeforeMotion b.existing b.moves b.rows b.order false).mapError (·.reason))
    unless (CommonValidator.checkFor s.promises a.pair).isOk && !plain.alternative.get.isOk do
      throw (IO.userError "overwritten descriptor failed to distinguish graph and effective checks")
    unless ((HostPromise.premisesFor ps).refs.lookup (.property IntrinsicName.object "defineProperty")).isNone do
      throw (IO.userError "write did not remove descriptor observation")
  let d := alternative tree
  let .ok w := d.result | throw (IO.userError s!"{label}: no successful offered certificate")
  have _handoff := PromisedWinner.handoff w
  let reached := if w.flag then Path.offered else Path.full
  unless d.path == reached && w.flag == expectedKept do
    throw (IO.userError s!"{label}: path {repr d.path}, retained={w.flag}")
  unless (promises s w.a != s.promises) == reduced do throw (IO.userError "wrong winning contract")
  let ids := (unitsOf w.a.pair.after.linked).map (·.id)
  let firstIds := if w.flag then [0,1,2,3] else [1,0,2,3]
  unless ids == firstIds ++ (if reduced then [4] else []) do throw (IO.userError s!"{label}: order {ids}")
  let entry := if w.flag then ["table.mjs", "key.mjs", "alias.mjs"] else ["key.mjs", "alias.mjs"]
  for (name, requests) in [("entry.mjs", entry), ("alias.mjs", ["table.mjs"]), ("table.mjs", []), ("key.mjs", [])] do
    let some m := w.a.candidate.find name | throw (IO.userError s!"{label}: missing {name}")
    let actual := m.imports.map (·.source)
    unless actual == requests do throw (IO.userError s!"{label}: {name} imports {actual}, expected {requests}")
  IO.println s!"{label}: retained={w.flag}, reduced={reduced}, ids={ids}"

public def main : IO Unit := do
  let cases : List (String × String × Bool) := [
    ("7", "11", false), ("new WeakMap([])", "{id:7}", true),
    ("Object.defineProperty", "true", false), ("1", "Object.defineProperty", false),
    ("Math.PI / 2", "true", false), ("7", "[11]", true), ("7", "{id:11}", true),
    ("[7]", "11", true), ("Math.PI", "11", false), ("new WeakMap([])", "11", true)]
  for (table, key, kept) in cases do
    let (s, b) ← Fixture.lastUse table key
    exercise s b s!"{table}/{key}" false kept
  let (s, b) ← withWrite
  exercise s b "overwritten Object.defineProperty" true true
  -- The naming guard is pair-specific: the plain transposition loses all
  -- observations while the retained order keeps its original contract.
  let (s, b) ← Fixture.lastUse "Object.defineProperty" "new WeakMap([])"
  let tree := buildWith s b (promised s)
  let .ready first _ := tree | throw (IO.userError "capture interval: no plain plan")
  unless first.effective.get == some [] do throw (IO.userError "capture interval: plain assumptions")
  let d := alternative tree
  let .ok w := d.result | throw (IO.userError "capture interval: no winner")
  unless d.path == .offered && w.flag && promises s w.a == [.ecmascript] do
    throw (IO.userError "capture interval: retained attempt inherited the plain contract")

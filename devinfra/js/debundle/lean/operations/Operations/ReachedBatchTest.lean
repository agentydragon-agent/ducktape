module

import Operations.ReachedCommon
import Operations.MixedBatchFixture
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection.Reached

private def entry := "entry.mjs"

private def initial (source : String) : IO GraphState := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [.ecmascript] entry input)

private def describe (v : Alternative) : String := match v with
  | .ok (tag, strength) => s!"{tag}:{strength.label}"
  | .error why => why.reason

private def report (name : String) (t : Trace Alternative) : IO Unit := do
  let row := fun (a : Check Alternative) => match a with
    | .beforeLink e => "before link: " ++ e.reason
    | .linked _ note out _ =>
      let old := match out with
        | .ok n => n.layout.strength.label
        | .error why => why.reason
      s!"ordinary={old}; common={describe note}"
  if let .checked p k := t then
    IO.println s!"{name} plain: {row p}"
    if let .checked r := k then IO.println s!"{name} retained: {row r}"
  IO.println s!"{name} common selection: {(commonDecision t).map describe}"

private def retained (blocked : Bool) : IO Unit := do
  let source := if blocked then
    "const table = new WeakMap([]); const key = new WeakMap([]); const barrier = new WeakMap([]); const alias = (new WeakMap([]), table); export const pair = [key, alias, barrier];"
    else "const table = new WeakMap([]); const key = { id: 7 }; const alias = table; export const pair = [key, alias];"
  let start ← initial source
  let table ← IO.ofExcept ((start.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  let moves := [⟨entry, "alias.mjs", [if blocked then 3 else 2], .exact ["table.mjs"]⟩]
  let t := observe s [] moves [] .checked (commonVisit s)
  let name := if blocked then "double refusal" else "stronger retained"
  report name t
  let .checked (.linked _ plain p _) (.checked (.linked _ kept k _)) := t
    | throw (IO.userError "expected two motion callbacks")
  let .error first := plain | throw (IO.userError s!"{name}: common plain was {describe plain}")
  unless first.reason == "conflicting schedule" do throw (IO.userError first.reason)
  if blocked then
    let .error retry := kept | throw (IO.userError "expected retained conflict")
    let some (.error _both) := commonDecision t | throw (IO.userError "expected no common winner")
    unless retry.reason == first.reason do throw (IO.userError retry.reason)
  else
    let .ok (true, .allOutcomes) := kept | throw (IO.userError s!"retained common: {describe kept}")
    let some (.ok (true, .allOutcomes)) := commonDecision t | throw (IO.userError "wrong common winner")
  match blocked, p, k, t.result with
  | false, .ok a, .ok b, .ok (true, n) =>
    unless a.layout.strength == .upToStop && b.layout.strength == .allOutcomes &&
        n.layout.strength == .allOutcomes do throw (IO.userError "wrong retained strength")
  | true, .error a, .error b, .error both =>
    let ids := fun (e : Refusal) => e.scheduleFailure.map fun f => f.namedUnits.map (·.id)
    unless ids a == some [0,1] && ids b == some [2,3] && both.reason == a.reason &&
        (both.retainedFailure.map (·.reason)) == some b.reason do throw (IO.userError "wrong combined blockers")
  | _, _, _, _ => throw (IO.userError "wrong retained decision")

public def main : IO Unit := do
  let s ← initial "const a = missingA; const b = missingB; export const sum = a + b;"
  let moves : List MoveOperation := [⟨entry, "a.mjs", [0], .declared []⟩, ⟨entry, "b.mjs", [1], .declared []⟩]
  let invalid := observe s [] moves [(entry, [])] .preserve (commonVisit s)
  let .prepareFailed why := invalid | throw (IO.userError "expected failure before either plan")
  unless why.reason.contains "inference" do throw (IO.userError why.reason)
  let invalidMove := observe s [] [⟨"absent.mjs", "z.mjs", [0], .exact []⟩] [] .checked (commonVisit s)
  let .plainPlanFailed why := invalidMove | throw (IO.userError "expected plain planning failure")
  unless why.planned do throw (IO.userError why.reason)
  let full := observe s [] moves [(entry, ["a.mjs","b.mjs"])] .checked (commonVisit s)
  let .checked (.linked _ (.ok (false, .allOutcomes)) _ _) .full := full | throw (IO.userError "retry was not bypassed")
  let .ok (false, next) := full.result | throw (IO.userError "full plain lost")
  unless next.layout.strength == .allOutcomes do throw (IO.userError "wrong full result")
  let equal := observe s [] moves [(entry, ["b.mjs","a.mjs"])] .checked (commonVisit s)
  let .checked (.linked _ (.error motion) _ _) .equalOrder := equal | throw (IO.userError "expected one link and two equal-order plans")
  let .error why := equal.result | throw (IO.userError "motion refusal lost")
  unless motion.reason == "conflicting schedule" && why.scheduleFailure.isSome && why.retainedFailure.isNone do throw (IO.userError why.reason)
  let some (.error pre) := commonDecision invalid | throw (IO.userError "lost preparation refusal")
  unless pre.reason.contains "inference" do throw (IO.userError pre.reason)
  let some (.error plan) := commonDecision invalidMove | throw (IO.userError "lost plan refusal")
  unless plan.planned do throw (IO.userError plan.reason)
  let earlyState ← IO.ofExcept MixedBatchFixture.earlyState
  let order := observe earlyState [] MixedBatchFixture.earlyMoves [] .preserve (commonVisit earlyState)
  let .checked (.beforeLink early) .preserve := order | throw (IO.userError "order refusal reached a pair")
  unless early.reason.contains "phases change startup order at position 0" do throw (IO.userError early.reason)
  let original ← IO.ofExcept (MixedBatchFixture.fixture false)
  let rows := [(MixedBatchFixture.library, [MixedBatchFixture.left, MixedBatchFixture.right])]
  let exports := observe original [] MixedBatchFixture.moves rows .checked (commonVisit original)
  report "export only" exports
  let .checked (.linked _ (.error api) (.error legacy) _) .equalOrder := exports
    | throw (IO.userError "wrong export-only visits")
  unless api.reason == legacy.reason && api.reason.contains "extra 1" && api.reason.contains "hidden" &&
      api.scheduleFailure.isNone && legacy.scheduleFailure.isNone do throw (IO.userError api.reason)
  report "full" full
  report "equal order" equal
  retained false
  retained true

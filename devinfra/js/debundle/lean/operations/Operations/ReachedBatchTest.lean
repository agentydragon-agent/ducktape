module

import Operations.ReachedBatch
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection.Reached

private def entry := "entry.mjs"

private def initial (source : String) : IO GraphState := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [.ecmascript] entry input)

private def orders (s : GraphState) : Visit s (Bool × List Nat × List Nat) :=
  fun flag _ pair => (flag, (unitsOf pair.before.linked).map (·.id), (unitsOf pair.after.linked).map (·.id))

private def retained (blocked : Bool) : IO Unit := do
  let source := if blocked then
    "const table = new WeakMap([]); const key = new WeakMap([]); const barrier = new WeakMap([]); const alias = (new WeakMap([]), table); export const pair = [key, alias, barrier];"
    else "const table = new WeakMap([]); const key = { id: 7 }; const alias = table; export const pair = [key, alias];"
  let start ← initial source
  let table ← IO.ofExcept ((start.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  let moves := [⟨entry, "alias.mjs", [if blocked then 3 else 2], .exact ["table.mjs"]⟩]
  let t := observe s [] moves [] .checked (orders s)
  let .checked (.linked _ (false, p0, p1) p _) (.checked (.linked _ (true, k0, k1) k _)) := t
    | throw (IO.userError "expected two motion callbacks")
  unless !p0.isEmpty && p0 == k0 && p1 != k1 do throw (IO.userError "wrong linked rows")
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
  let invalid := observe s [] moves [(entry, [])] .preserve (orders s)
  let .prepareFailed why := invalid | throw (IO.userError "expected failure before either plan")
  unless why.reason.contains "inference" do throw (IO.userError why.reason)
  let invalidMove := observe s [] [⟨"absent.mjs", "z.mjs", [0], .exact []⟩] [] .checked (orders s)
  let .plainPlanFailed why := invalidMove | throw (IO.userError "expected plain planning failure")
  unless why.planned do throw (IO.userError why.reason)
  let full := observe s [] moves [(entry, ["a.mjs","b.mjs"])] .checked (orders s)
  let .checked (.linked _ (false, src, dst) _ _) .full := full | throw (IO.userError "retry was not bypassed")
  let .ok (false, next) := full.result | throw (IO.userError "full plain lost")
  unless src == dst && next.layout.strength == .allOutcomes do throw (IO.userError "wrong full result")
  let equal := observe s [] moves [(entry, ["b.mjs","a.mjs"])] .checked (orders s)
  let .checked (.linked _ (false, src, dst) _ _) .equalOrder := equal | throw (IO.userError "expected one link and two equal-order plans")
  let .error why := equal.result | throw (IO.userError "motion refusal lost")
  unless src != dst && why.scheduleFailure.isSome && why.retainedFailure.isNone do throw (IO.userError why.reason)
  retained false
  retained true

module

import Operations.ReachedCommon
import Operations.LibraryBatch
import Operations.OperationLog

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection.Reached Lean

private def phase (s : GraphState) (existing : List String) (op : Operation) (count : Nat) : IO (Trace Alternative) := do
  let .batch ms rows order := op | throw (IO.userError "expected atomic batch")
  return observe s existing ms rows order fun flag q pair exports =>
    if (unitsOf pair.before.linked).length == count && (unitsOf pair.after.linked).length == count then
      commonVisit s flag q pair exports
    else .error (Refusal.ofReason "wrong row count")

private def full (t : Trace Alternative) (s : GraphState) : IO Unit := do
  let .checked (.linked _ (.ok (false, .allOutcomes)) (.ok _) _) .full := t | throw (IO.userError "not an exact plain visit")
  let .ok (false, next) := t.result | throw (IO.userError "wrong original winner")
  let some (.ok (false, .allOutcomes)) := commonDecision t | throw (IO.userError "wrong or unobserved common winner")
  unless next.layout.strength == .allOutcomes && next.startupUnits == s.startupUnits do
    throw (IO.userError "wrong original strength or startup order")
  IO.println "selected motion=all-outcomes common=all-outcomes entry/all-module exports=passed retry=full winner=plain"

private def refusal (a : Check Alternative) (ids : List Nat) : IO Refusal := do
  let .linked _ (.error common) (.error legacy) _ := a | throw (IO.userError "expected a reached refusal")
  let named := legacy.scheduleFailure.map fun f => f.namedUnits.map (·.id)
  IO.println s!"original={legacy.reason}; common={common.reason}; export gate not forced"
  unless named == some ids && common.reason == "conflicting schedule" do throw (IO.userError s!"wrong named units {named} or common reason")
  return legacy

private def raw (entry log : System.FilePath) : IO Unit := do
  let parsed ← EsmSplit.ModuleFiles.loadModule entry
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program parsed.writtenImports parsed.constructorOffsets)
  let files ← discover file (← IO.ofExcept file.dependencies) (entry.parent.getD ".") false ["entry.mjs"] []
  let ops ← IO.ofExcept (Operation.parseLog (← IO.ofExcept (Json.parse (← IO.FS.readFile log))))
  let [first,second,last] := ops | throw (IO.userError "expected three operations")
  let initial ← IO.ofExcept (GraphState.init [.ecmascript] "entry.mjs" files)
  let one ← IO.ofExcept ((initial.apply first []).mapError (·.reason))
  let two ← IO.ofExcept ((one.apply second []).mapError (·.reason))
  let t ← phase two [] last 5
  let .checked p (.checked k) := t | throw (IO.userError "retained attempt missing")
  let a ← refusal p [0,1]
  let b ← refusal k [2,3]
  let .error e := t.result | throw (IO.userError "unexpected winner")
  let some (.error c) := commonDecision t | throw (IO.userError "unexpected common selection")
  unless e.reason == a.reason && e.retainedFailure.map (·.reason) == some b.reason &&
      c.reason == "conflicting schedule" && c.retainedFailure.map (·.reason) == some c.reason do
    throw (IO.userError "wrong two-refusal receipt")
  IO.println "raw op3: retry=checked winner=none"

public def main (args : List String) : IO Unit := do
  if let ["raw",entry,log] := args then return ← raw entry log
  let name :: entry :: spec :: rename :: n :: promises := args | throw (IO.userError "expected library fixture")
  let some count := n.toNat? | throw (IO.userError "expected row count")
  let ps ← IO.ofExcept (promises.mapM HostPromise.ofId)
  let input ← LibraryBatch.load entry spec (rename == "true") ps
  let s := input.initial
  IO.println s!"library={name} rows={count} promises={promises}"
  let t ← phase s input.existing (Resolved.Step.batch input.steps) count
  if name != "zod" && name != "yaml" then return ← full t s
  let .checked p .equalOrder := t | throw (IO.userError "expected equal-order suppression")
  let why ← refusal p (if name == "yaml" then [3,4,0] else [7,8,9,3])
  let .error first := t.result | throw (IO.userError "unexpected ordinary winner")
  let some (.error common) := commonDecision t | throw (IO.userError "unexpected or unobserved common winner")
  unless first.reason == why.reason && first.retainedFailure.isNone && common.reason == "conflicting schedule" do
    throw (IO.userError "wrong ordinary first refusal")
  let some (step,_) := Resolved.sourceOrder? s input.existing [input.chunk] input.steps | throw (IO.userError "missing source-order proposal")
  IO.println "ordinary retry=equalOrder winner=none; checking source-order"
  full (← phase s input.existing (Resolved.Step.batch [step]) count) s

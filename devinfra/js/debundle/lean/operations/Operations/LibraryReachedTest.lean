module

import Operations.OfferGraph
import Operations.LibraryBatch
import Operations.OperationLog

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations BatchSelection Lean

private def batch (existing : List String) (op : Operation) : IO OfferTree.Batch := do
  let .batch ms rows order := op | throw (IO.userError "expected atomic batch")
  return ⟨existing, ms, rows, order⟩

private def requests (p : Program) :=
  p.modules.map fun m => (m.name, m.imports.map (·.source))

/-- Use the already selected alternative. The graph constructor does not rerun selection. -/
private def full (s : GraphState) (b : OfferTree.Batch) (t : OfferTree.Tree (OfferTree.Accepted s b))
    (count : Nat) : IO Unit := do
  let old := OfferTree.original t
  let .checked (.linked _ _ (.ok plain) _) .full := old | throw (IO.userError "expected original plain/full")
  let .ok (false, selected) := old.result | throw (IO.userError "wrong original winner")
  let alt := OfferTree.alternative t
  let .ok w := alt.result | throw (IO.userError "common refused winner")
  unless alt.path == .full && !w.flag do throw (IO.userError "wrong independent retry decision")
  let i := OfferGraph.install w
  have _fromPlan := i.fromPlan
  have _candidate := i.step.target
  have _installed := i.step.installed
  have _exports : PreservesPublicExports s.before.modules s.installed w.a.candidate := w.cert.publicExports
  have _entry : SameExports s.installed w.a.candidate := w.cert.entry
  let next := i.step.next
  let link ← IO.ofExcept next.layout.link
  let rows := (unitsOf link.linked).map (·.id)
  let req := requests next.checked.program
  unless rows.length == count && rows == s.startupUnits && rows == selected.startupUnits &&
      rows == (unitsOf w.a.pair.after.linked).map (·.id) && req == requests w.a.program &&
      req == requests selected.checked.program && next.layout.moves == s.layout.moves ++ b.moves &&
      plain.layout.strength == .allOutcomes && next.layout.strength == .allOutcomes do
    throw (IO.userError "installed graph changed selected rows, moves, raw requests or strength")
  IO.println s!"original=plain/full common=plain/full retries=skipped rows={rows.length} installed module request lists={req.length} entry/public exports=certified requests={(toJson req).compress}"

private def refused (old : Reached.Check Unit) (alt : Except Refusal α) (ids : List Nat) : IO Refusal := do
  let .linked parts _ (.error legacy) _ := old | throw (IO.userError "expected linked original refusal")
  let .error common := alt | throw (IO.userError "unexpected alternative success")
  let named := legacy.scheduleFailure.map fun f => f.namedUnits.map (·.id)
  unless named == some ids && common.reason == "conflicting schedule" do
    throw (IO.userError s!"wrong refusal: {named}, {common.reason}")
  let req := parts.toList.flatMap fun part => part.modules.map fun m => (m.name, m.imports.map (·.source))
  IO.println s!"shared request lists={(toJson req).compress}"
  IO.println s!"original={legacy.reason}; common={common.reason}; post-motion exports=skipped"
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
  let b ← batch [] last
  let tree := OfferTree.build two b
  let old := OfferTree.original tree
  let alt := OfferTree.alternative tree
  let .checked p (.checked k) := old | throw (IO.userError "original did not visit retained")
  unless alt.path == .offered do throw (IO.userError "common did not independently visit retained")
  let .ready first kept := tree | throw (IO.userError "expected shared plain cell")
  let .offered r := kept.get | throw (IO.userError "expected shared retained cell")
  let a ← refused p first.alternative.get [0,1]
  let z ← refused k r.alternative.get [2,3]
  let .error e := old.result | throw (IO.userError "unexpected original winner")
  let .error c := alt.result | throw (IO.userError "unexpected common winner")
  unless e.reason == a.reason && e.retainedFailure.map (·.reason) == some z.reason &&
      c.reason == "conflicting schedule" && c.retainedFailure.map (·.reason) == some c.reason do
    throw (IO.userError "wrong two-refusal receipt")
  IO.println "raw op3: independently offered retained twice; neither projection selects a graph"

public def main (args : List String) : IO Unit := do
  if let ["raw",entry,log] := args then return ← raw entry log
  let name :: entry :: spec :: rename :: n :: promises := args | throw (IO.userError "expected library fixture")
  let some count := n.toNat? | throw (IO.userError "expected row count")
  let ps ← IO.ofExcept (promises.mapM HostPromise.ofId)
  let input ← LibraryBatch.load entry spec (rename == "true") ps
  let s := input.initial
  IO.println s!"library={name} rows={count} promises={promises}"
  let b ← batch input.existing (Resolved.Step.batch input.steps)
  let t := OfferTree.build s b
  if name != "zod" && name != "yaml" then return ← full s b t count
  let old := OfferTree.original t
  let alt := OfferTree.alternative t
  let .checked p .equalOrder := old | throw (IO.userError "unexpected original retry")
  unless alt.path == .equalOrder do throw (IO.userError "unexpected common retry")
  let .ready first _ := t | throw (IO.userError "expected plain offer")
  let why ← refused p first.alternative.get (if name == "yaml" then [3,4,0] else [7,8,9,3])
  let .error prev := old.result | throw (IO.userError "unexpected original ordinary winner")
  let .error common := alt.result | throw (IO.userError "unexpected common ordinary winner")
  unless prev.reason == why.reason && prev.retainedFailure.isNone && common.reason == "conflicting schedule" &&
      common.retainedFailure.isNone do throw (IO.userError "wrong ordinary refusal")
  let some (step,_) := Resolved.sourceOrder? s input.existing [input.chunk] input.steps | throw (IO.userError "missing source-order proposal")
  let ordered ← batch input.existing (Resolved.Step.batch [step])
  IO.println "ordinary retry=equalOrder on both; checking separate source-order proposal"
  full s ordered (OfferTree.build s ordered) count

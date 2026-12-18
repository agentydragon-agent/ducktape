module

import Operations.ScalarAuthoredReceipt
import Operations.BatchWinnerTestSupport

open CoreJS EsmSplit EsmSplit.Approaches.Operations ModuleFiles ScalarAuthored

public def main (args : List String) : IO Unit := do
  let [dir, out, reference, digest] := args | throw (IO.userError "expected fixture, output, reference file and digest")
  let root := System.FilePath.mk dir
  let f ← ScalarAuthored.load root
  let config := f.tree.config
  let grouped := {config with unassignedMode := #[("main", .perAtomicGroup)]}
  let .error why := ScalarAuthored.resolve {f with tree := {f.tree with config := grouped}} |
    throw (IO.userError "accepted grouping with an unclaimed entry unit")
  unless why.contains "per_atomic_group is unsupported for unclaimed executable unit 3" do
    throw (IO.userError s!"unexpected residual refusal: {why}")
  let h ← IO.ofExcept (ScalarAuthored.resolve f)
  unless h.spec.sourceSha256 == some digest do throw (IO.userError "selector digest differs from the selected source")
  let selected ← IO.FS.readBinFile reference
  let p ← IO.ofExcept h.prepare
  let .batch moves rows mode := Resolved.Step.batch h.steps | throw (IO.userError "expected one batch")
  let plain ← BatchWinnerTestSupport.inspect p.initial moves rows mode false
  let kept ← BatchWinnerTestSupport.inspect p.initial moves rows mode true
  -- Both flags match the emitted installation. Only the chooser tells us
  -- which won: the first all-outcomes result short-circuits even an offered tie.
  let .ok (false, .allOutcomes) := BatchWinnerTestSupport.winner plain.val.resume.get (some kept.val.resume.get)
    | throw (IO.userError "expected the plain authored attempt")
  for candidate in [plain.val, kept.val] do
    unless (candidate.resume.get matches .ok .allOutcomes) &&
        (SyntaxMatch.programEq candidate.candidate p.final.layout.installed).isSome do
      throw (IO.userError "expected indistinguishable authored installations")
  -- Changing only the batch order policy leaves the selected moves and
  -- request list untouched. The preserve planner rejects the declared lists.
  let .error order := p.initial.apply (.batch ScalarTree.moves ScalarTree.requests .preserve) [] |
    throw (IO.userError "preserve admitted the checked-order interleaving")
  unless order.reason == "inference needs one source and no declared import lists" do throw (IO.userError order.reason)
  let out := System.FilePath.mk out
  let stage (dest work : String) (fuel : Nat) := ScalarTree.stage p (out / dest) (out / work) fun tree physical => do
    return (⟨tree, ← receipt h p selected fuel tree physical⟩ : (t : Readback) × Receipt h p selected fuel t)
  let ⟨_, accepted⟩ ← IO.ofExcept (← stage "emitted" "work" 128)
  unless accepted.bindings.lookup "result" == some accepted.cell do throw (IO.userError "missing live export")
  let .error "machine evaluation exhausted" ← stage "short" "short-work" 1 |
    throw (IO.userError "expected startup refusal at one tick")
  if ← (out / "short").pathExists then throw (IO.userError "exhausted startup was promoted")

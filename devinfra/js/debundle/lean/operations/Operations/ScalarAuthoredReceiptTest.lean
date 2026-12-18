module

import Operations.ScalarAuthoredReceipt

open CoreJS EsmSplit EsmSplit.Approaches.Operations ModuleFiles ScalarAuthored

public def main (args : List String) : IO Unit := do
  let [dir, out] := args | throw (IO.userError "expected fixture and output directories")
  let root := System.FilePath.mk dir
  let f ← ScalarAuthored.load root
  let config := f.tree.config
  let grouped := {config with unassignedMode := #[("main", .perAtomicGroup)]}
  let .error why := ScalarAuthored.resolve {f with tree := {f.tree with config := grouped}} |
    throw (IO.userError "accepted grouping with an unclaimed entry unit")
  unless why.contains "per_atomic_group is unsupported for unclaimed executable unit 3" do
    throw (IO.userError s!"unexpected residual refusal: {why}")
  let h ← IO.ofExcept (ScalarAuthored.resolve f)
  let p ← IO.ofExcept h.prepare
  -- Changing only the batch order policy leaves the selected moves and
  -- request list untouched. The preserve planner rejects the declared lists.
  let .error order := p.initial.apply (.batch ScalarTree.moves ScalarTree.requests .preserve) [] |
    throw (IO.userError "preserve admitted the checked-order interleaving")
  unless order.reason == "inference needs one source and no declared import lists" do throw (IO.userError order.reason)
  let out := System.FilePath.mk out
  let stage (dest work : String) (fuel : Nat) := ScalarTree.stage p (out / dest) (out / work) fun tree physical => do
    return (⟨tree, ← receipt h p fuel tree physical⟩ : (t : Readback) × Receipt h p fuel t)
  let ⟨_, accepted⟩ ← IO.ofExcept (← stage "emitted" "work" 128)
  unless accepted.bindings.lookup "result" == some accepted.cell do throw (IO.userError "missing live export")
  let .error "machine evaluation exhausted" ← stage "short" "short-work" 1 |
    throw (IO.userError "expected startup refusal at one tick")
  if ← (out / "short").pathExists then throw (IO.userError "exhausted startup was promoted")
  -- Same selectors, unit IDs, owners and batch; the selected source now computes 17.
  let changed ← IO.ofExcept (ScalarAuthored.resolve {f with text := f.text.replace "a = 2" "a = 5"})
  let plan ← IO.ofExcept changed.prepare
  let .error "unexpected live result" ← ScalarTree.stage plan (out / "changed") (out / "changed-work")
      (fun tree checked => do let _ ← receipt changed plan 128 tree checked; pure ()) |
    throw (IO.userError "accepted a different value on the same layout")
  if ← (out / "changed").pathExists then throw (IO.userError "incorrect live result was promoted")

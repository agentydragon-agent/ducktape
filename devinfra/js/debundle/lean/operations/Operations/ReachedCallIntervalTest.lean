module

import Operations.ReachedCallInterval
import Operations.CorpusBatchFixture
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def snapshot (p : Program) : Except String Float := do
  let linked := (← checkLink p).forWorld ScalarStartup.world []
  let api ← EntryExports.resolve p.entry linked.linked
  let some addr := api.lookup "snapshot" | throw "missing snapshot"
  let .ok () s := Machine.runProgram ScalarStartup.world [] 128 p | throw "did not finish"
  let some (.num value) := (s.cellAt addr).bind (·.value) | throw "not numeric"
  return value

private def run (dir : System.FilePath) (entry config : String) (peers : Nat) : IO Unit := do
  let (state,.batch moves imports order) ← CorpusBatchFixture.load dir entry config [.ecmascript] |
    throw (IO.userError "not a batch")
  let a ← IO.ofExcept ((state.inspectBatch [] moves imports order false).mapError (·.reason))
  let source := AlignedScalarRows.source a.pair
  let target := AlignedScalarRows.target a.pair
  let crossed := config == "unsafe.yaml"
  let lo := if crossed then 2 else 3
  let c := 3 + peers
  unless source == List.range (c+1) && target == List.range lo ++ [c] ++ (List.range c).drop lo do
    throw (IO.userError s!"unexpected prepared rows: {source} -> {target}")
  let result := CommonValidator.checkWith a.pair fun _ => ReachedCallInterval.prepare a.pair
  match result with
  | .error why =>
    unless why == "conflicting schedule" && crossed && entry == "write.mjs" do throw (IO.userError why)
    unless (← IO.ofExcept (snapshot state.installed)) == 0 && (← IO.ofExcept (snapshot a.candidate)) == 1 do
      throw (IO.userError "missing counterexample")
    IO.println s!"{entry} {target}: refused writer, snapshot 0/1"
  | .ok cert =>
    if crossed && entry == "write.mjs" then throw (IO.userError "certified a counter write across a read")
    have _all := cert.layout.allOutcomes
    let src ← IO.ofExcept (ScalarStartup.source state.installed [] 128)
    have _normal := cert.layout.startup src (cert.checkpoint _ _ _)
    for n in [0,1] do
      match low : beforeJobs ScalarStartup.world [] n state.installed with
      | .fuel =>
        have _candidateFuel := (cert.checkpoint ScalarStartup.world [] n).symm.trans low
        pure ()
      | _ => throw (IO.userError "expected a low-fuel checkpoint")
    IO.println s!"{entry} {target}: all outcomes, low fuel 0/1 and normal startup"

public def main (args : List String) : IO Unit := do
  let [original, extended] := args | throw (IO.userError "expected two fixture roots")
  for (dir,peers) in [(original,1),(extended,2)] do
    for entry in ["constant.mjs","capture.mjs","write.mjs"] do
      for config in ["safe.yaml","unsafe.yaml"] do run dir entry config peers

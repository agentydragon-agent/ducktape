module

import Operations.PreparedCapturePlan
import Operations.AttemptComparison
import Operations.CorpusBatchFixture
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def snapshot (p : Program) : Except String Float := do
  let link := (← checkLink p).forWorld ScalarStartup.world []
  let exports ← EntryExports.resolve p.entry link.linked
  let some cell := exports.lookup "snapshot" | throw "missing snapshot"
  let .ok () t := Machine.runProgram ScalarStartup.world [] 128 p | throw "startup stopped"
  let some (.num n) := (t.cellAt cell).bind (·.value) | throw "snapshot is not a live number"
  return n

private def run (root : System.FilePath) (file config : String) : IO Unit := do
  let (s,.batch ms req order) ← CorpusBatchFixture.load root file config [.ecmascript]
    | throw (IO.userError "expected authored batch")
  let crossed := config == "unsafe.yaml"
  let writer := file == "write.mjs"
  for retain in [false,true] do
    match seen : s.inspectBatch [] ms req order retain with
    | .error why => throw (IO.userError why.reason)
    | .ok a =>
      let row := AttemptComparison.ofInspection seen
      let ids := AlignedScalarRows.target a.pair
      unless ids == (if crossed then [0,1,4,2,3] else [0,1,2,4,3]) do throw (IO.userError "different target")
      let old ← match row.legacy with
        | .ok k =>
          unless (!crossed && k == .allOutcomes) || (crossed && file == "constant.mjs" && k == .upToStop) do
            throw (IO.userError k.label)
          pure k.label
        | .error why =>
          unless crossed && file != "constant.mjs" && why.scheduleFailure.isSome do throw (IO.userError why.reason)
          pure "schedule refusal"
      let .error "conflicting schedule" := row.scalar | throw (IO.userError "unexpected legacy scalar verdict")
      match PreparedCapturePlan.check a.pair with
      | .error why =>
        unless crossed && writer && why == "conflicting schedule" do throw (IO.userError why)
        unless (← IO.ofExcept (snapshot s.installed)) == 0 && (← IO.ofExcept (snapshot a.candidate)) == 1 do
          throw (IO.userError "writer did not change snapshot")
        IO.println s!"{file} {ids} retain={retain} old={old} guarded=conflict snapshot=0/1"
      | .ok cert =>
        if crossed && writer then throw (IO.userError "certified crossed writer")
        have _eval := cert.layout.allOutcomes
        let src ← IO.ofExcept (ScalarStartup.source s.installed [] 128)
        have _normal := cert.layout.startup src (cert.checkpoint _ _ _)
        IO.println s!"{file} {ids} retain={retain} old={old} guarded=all-outcomes checkpoint=startup@128"

public def main (args : List String) : IO Unit := do
  let [root] := args | throw (IO.userError "expected fixture root")
  for file in ["constant.mjs","capture.mjs","write.mjs"] do
    for config in ["safe.yaml","unsafe.yaml"] do run root file config

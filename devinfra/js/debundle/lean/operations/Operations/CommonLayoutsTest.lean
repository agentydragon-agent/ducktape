module

import Operations.CommonEntry
import Operations.CorpusBatchFixture
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def observe (p : Program) (name : String) : Except String String := do
  let l := (← checkLink p).forWorld ScalarStartup.world []
  let exports ← EntryExports.resolve p.entry l.linked
  let some a := exports.lookup name | throw "missing export"
  match Machine.runProgram ScalarStartup.world [] 128 p with
  | .throw _ _ => return "throw"
  | .ok () s =>
    let some (.num v) := (s.cellAt a).bind (·.value) | throw "not a number"
    return toString v
  | _ => throw "unexpected startup result"

private def exercise (root : System.FilePath) (file config : String) (bad : Bool)
    (exported : String) (old new : String) : IO Unit := do
  let (state,.batch ms req ord) ← CorpusBatchFixture.load root file config [.ecmascript]
    | throw (IO.userError "expected authored batch")
  for retain in [false,true] do
    let a ← IO.ofExcept ((state.inspectBatch [] ms req ord retain).mapError (·.reason))
    let p := state.installed
    let q := a.candidate
    unless (← IO.ofExcept (observe p exported)) == old && (← IO.ofExcept (observe q exported)) == new do
      throw (IO.userError s!"unexpected {exported} in {file}/{config}")
    match CommonValidator.check a.pair with
    | .ok c =>
      if bad then throw (IO.userError s!"accepted {file}/{config}")
      have _full := c.layout.allOutcomes
      let src ← IO.ofExcept (ScalarStartup.source p [] 128)
      have _normal := c.layout.startup src (c.checkpoint _ _ _)
      for n in [0,1] do
        let .fuel := beforeJobs ScalarStartup.world [] n p | throw (IO.userError "expected low fuel")
        let .fuel := beforeJobs ScalarStartup.world [] n q | throw (IO.userError "changed low fuel")
    | .error why => unless bad && why == "conflicting schedule" do throw (IO.userError why)
    IO.println s!"{file}/{config} retain={retain} {AlignedScalarRows.target a.pair}: {exported} {old}/{new}"

public def main (args : List String) : IO Unit := do
  let [calls,arith] := args | throw (IO.userError "expected capture and arithmetic roots")
  for (file,v) in [("constant.mjs","0.000000"),("capture.mjs","3.000000"),("write.mjs","0.000000")] do
    for early in [false,true] do
      let bad := early && file == "write.mjs"
      exercise calls file (if early then "unsafe.yaml" else "safe.yaml") bad "snapshot" v (if bad then "1.000000" else v)
  for (file,config,bad,v) in [("entry.mjs","cross.yaml",false,"10.000000"),
      ("entry.mjs","independent.yaml",false,"10.000000"),("snapshot.mjs","snapshot.yaml",false,"10.000000"),
      ("entry.mjs","early.yaml",true,"throw"),("entry.mjs","advance.yaml",true,"15.000000")] do
    exercise arith file config bad "before" "10.000000" v

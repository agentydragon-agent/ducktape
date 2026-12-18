module

import Operations.ScalarAuthoredReceipt

open CoreJS EsmSplit EsmSplit.Approaches.Operations ModuleFiles ScalarAuthored

/-- A single successful authored publication, with no refused or repeated
attempt in the same process. Run under an external profiler. The receipt
checks the supplied reference bytes, the installed graph and normal startup. -/
public def main (args : List String) : IO Unit := do
  let [fixturePath, referencePath, outPath] := args |
    throw (IO.userError "expected fixture directory, reference file and fresh output directory")
  let frozen ← ScalarAuthored.load fixturePath
  let selected ← IO.FS.readBinFile referencePath
  let handoff ← IO.ofExcept (ScalarAuthored.resolve frozen)
  let plan ← IO.ofExcept handoff.prepare
  let out := System.FilePath.mk outPath
  let _ ← IO.ofExcept (← ScalarTree.stage plan (out / "emitted") (out / "work") fun tree physical => do
    return (⟨tree, ← receipt handoff plan selected 128 tree physical⟩ : (t : Readback) × Receipt handoff plan selected 128 t))

module

import Operations.LeadingAllocView
import Operations.AlignedScalarFixture
import Operations.Graph
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def validate (links : CheckedProbePair p q) : Except String (CommonValidator.Result p q) :=
  CommonValidator.checkView links fun prep => do
    let some summary := LeadingAllocView.leading? prep | throw "unsupported leading allocation"
    return .guarded summary

/-- Inspect the actual plain graph after extracting the two prior owners. -/
private def lastUse (table key : String) : IO Unit := do
  let entry := "entry.mjs"
  let text := s!"const table = {table}; const key = {key}; const alias = table; export const pair = [key, alias];"
  let parsed ← IO.ofExcept (NativeJs.resolveSource text)
  let f ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push f)
  let base ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let t ← IO.ofExcept ((base.apply (.move ⟨entry,"table.mjs",[0],.exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((t.apply (.move ⟨entry,"key.mjs",[1],.exact []⟩) []).mapError (·.reason))
  let moves := [⟨entry,"alias.mjs",[2],.exact ["table.mjs"]⟩]
  let a ← IO.ofExcept ((s.observeBeforeMotion [] moves [] .checked false).mapError (·.reason))
  unless (unitsOf a.pair.before.linked).map (·.id) == [0,1,2,3] &&
      (unitsOf a.pair.after.linked).map (·.id) == [1,0,2,3] do
    throw (IO.userError "wrong graph inversion")
  let c ← IO.ofExcept (validate a.pair)
  have _eval := (c.exactLayout s.promises).allOutcomes
  have _machine := c.checkpoint
  discard <| IO.ofExcept (a.checkExports.get.mapError (·.reason))

private def changed (src dst : String) (srcIds dstIds : List Nat) : IO Unit := do
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",srcIds,src)])
  let q ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",dstIds,dst)])
  let pair ← IO.ofExcept (checkProbePair p q)
  if (validate pair).isOk then throw (IO.userError s!"unexpected allocation proof: {dst}")

public def main : IO Unit := do
  lastUse "7" "[11]"
  lastUse "7" "{id:11}"
  lastUse "[7]" "11"
  for (a,b) in [("const a=[7];","const b=[11];"), ("const a=7;","const b=[new WeakMap([])];"),
      ("const a={other:7};", "const b=11;")] do
    changed (a++b) (b++a) [41,7] [7,41]
  changed "const a=7;const b={id:11};" "const b={other:11};const a=7;" [41,7] [7,41]
  changed "const a=7;const b=[11];const c=9;const d=8;"
    "const b=[11];const a=7;const d=8;const c=9;" [41,7,9,8] [7,41,8,9]

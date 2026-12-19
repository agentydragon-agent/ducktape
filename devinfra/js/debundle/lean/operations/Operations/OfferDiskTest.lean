module

import Operations.OfferGraph
import Operations.OfferReadback
import Operations.ScalarStartup
import Operations.ScalarTree

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles BatchSelection

private def entry := "entry.mjs"
private def table : MoveOperation := ⟨entry, "table.mjs", [0], .exact []⟩
private def key : MoveOperation := ⟨entry, "key.mjs", [1], .exact []⟩
private def aliasMove : MoveOperation := ⟨entry, "alias.mjs", [2], .exact ["table.mjs"]⟩
private def batch : OfferTree.Batch := {existing := [], moves := [aliasMove], rows := [], order := .checked}

private structure Fixture where
  input : GraphInput
  initial : GraphState
  moved : GraphState
  selected : OfferGraph.Installed moved batch

private def prepare (rhs : String) (retain : Bool) (value := "true") (suffix := "") : IO Fixture := do
  let text := s!"const table = {rhs}; const key = {value}; const alias = table; export const pair = [key, alias];{suffix}"
  let parsed ← IO.ofExcept (NativeJs.resolveSource text)
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let initial ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let first ← IO.ofExcept ((initial.apply (.move table) []).mapError (·.reason))
  let moved ← IO.ofExcept ((first.apply (.move key) []).mapError (·.reason))
  let run := OfferGraph.run moved batch
  let i ← IO.ofExcept (run.result.mapError (·.reason))
  unless run.path == (if retain then .offered else .full) && i.winner.flag == retain &&
      i.step.next.layout.moves == [table, key, aliasMove] do
    throw (IO.userError "unexpected selection or placement history")
  return ⟨input, initial, moved, i⟩

private def verify (f : Fixture) (tree : Readback) : Except String Unit := do
  let i := f.selected
  let next := i.step.next
  let ⟨physical⟩ ← GraphRealization.check f.input f.initial next tree
  let src ← ScalarStartup.source f.moved.installed next.startupDisplay 128
  let .isTrue ps := decEq next.promises [.ecmascript] | throw "unexpected host promises"
  have source : StartupCompletes next.promises f.moved.installed next.startupDisplay ScalarStartup.world 128 :=
    ⟨ps.symm ▸ src.admitted, src.final, src.normal⟩
  have receipt := OfferReadback.ofChecked i physical source
  let actual := GraphRealization.decode f.input next tree
  let decoded ← actual
  let requests := fun name => (decoded.find name).map fun m => (m.imports.map (·.source)).eraseDups
  let expected := (if i.winner.flag then ["table.mjs"] else []) ++ ["key.mjs", "alias.mjs"]
  unless requests entry == some expected && requests "alias.mjs" == some ["table.mjs"] &&
      requests "table.mjs" == some [] && requests "key.mjs" == some [] do
    throw s!"unexpected staged requests: {requests entry}, {requests "alias.mjs"}"
  match installed : reinstall actual next.templates with
  | .error why => throw why
  | .ok output =>
    have same : output = i.winner.a.candidate := Except.ok.inj (installed.symm.trans receipt.files.installed)
    have _startup : StartupAt next.promises f.moved.installed output next.startupDisplay ScalarStartup.world 128 :=
      same.symm ▸ receipt.machine
    let link := (← checkLink output).forWorld ScalarStartup.world next.startupDisplay
    let original ← EntryExports.resolve entry src.linked.linked
    let staged ← EntryExports.resolve entry link.linked
    let some cell := original.lookup "pair" | throw "missing original export"
    unless staged.lookup "pair" == some cell do throw "changed public cell"
    let .ok () final := Machine.runProgram ScalarStartup.world next.startupDisplay 128 output |
      throw "staged startup did not complete"
    for st in [src.final, final] do
      let some (.obj addr) := (st.cellAt cell).bind Binding.value | throw "missing public array"
      let some arr := st.objAt addr | throw "unallocated public array"
      let value := if i.winner.flag then Val.host Object.definePropertyHandle else .num 7
      unless arr.props.lookup (.str "0") == some (.data (.bool true) true true true) &&
          arr.props.lookup (.str "1") == some (.data value true true true) do throw "changed public array"

private def stage (root : System.FilePath) (name : String) (f : Fixture) (files : GraphState)
    (failure : Option String := none) : IO Unit := do
  let out := root / name
  let parts ← IO.ofExcept (ScalarTree.outputParts files)
  let result ← certifyOutput parts out (root / (name ++ "-work")) fun tree => pure (verify f tree)
  match result, failure with
  | .ok (), none => IO.println s!"{name}: promoted"
  | .error why, some expected =>
    unless why == expected && !(← out.pathExists) do throw (IO.userError s!"{name}: {why}")
    IO.println s!"{name}: {why}; no destination"
  | .error why, none => throw (IO.userError s!"{name}: {why}")
  | .ok (), some _ => throw (IO.userError s!"{name}: unexpected promotion")

private def exercise (root : System.FilePath) (name rhs : String) (retain : Bool) : IO Unit := do
  let f ← prepare rhs retain
  stage root name f f.selected.step.next
  let mismatch := some "reread output differs from the constructed CoreJS program"
  -- Same source and moves, opposite request policy. Never force the legacy continuation.
  let other ← IO.ofExcept ((f.moved.inspectBatch [] batch.moves [] .checked (!retain)).mapError (·.reason))
  stage root (name ++ "-opposite") f { f.moved with parts := other.parts } mismatch
  let stale ← prepare rhs retain "false"
  stage root (name ++ "-stale") f stale.selected.step.next mismatch

public def main (args : List String) : IO Unit := do
  let [root] := args | throw (IO.userError "expected work directory")
  exercise root "plain" "7" false
  exercise root "retained" "Object.defineProperty" true
  let stop ← prepare "Object.defineProperty" true "true" "throw 7;"
  stage root "throw" stop stop.selected.step.next (some "machine evaluation did not complete normally")

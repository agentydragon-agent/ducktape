module

import Operations.OfferReadback
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles BatchSelection

private def exercise (root : System.FilePath) (capture : Bool) : IO Unit := do
  let entry := "entry.mjs"
  let rhs := if capture then "Object.defineProperty" else "7"
  let parsed ← IO.ofExcept (NativeJs.resolveSource ("const table = " ++ rhs ++
    "; const key = true; const alias = table; export const pair = [key, alias];"))
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let initial ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let table ← IO.ofExcept ((initial.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  let b : OfferTree.Batch := ⟨[], [⟨entry, "alias.mjs", [2], .exact ["table.mjs"]⟩], [], .checked⟩
  let i ← IO.ofExcept ((OfferGraph.run s b).result.mapError (·.reason))
  unless i.winner.flag == capture do throw (IO.userError "unexpected winning plan")
  let next := i.step.next
  let outputs ← next.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩ next.nodes
      part.file.source (some part.file.name) part.renames.display)
    pure ({programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames} : OutputPart)
  let original := i.winner.a.pair.before
  let d := next.startupDisplay
  let reference := ReferenceRun.of original next.promises (display := d)
  let w := (ReferenceRun.select original next.promises (referenceWorld next.promises)).1
  let ⟨source⟩ ← IO.ofExcept reference.certificate
  let out := root / "out"
  let verdict ← certifyOutput (α := Unit) outputs out (root / "work") fun tree => do
    let ⟨physical⟩ ← IO.ofExcept (GraphRealization.check input initial next tree)
    have staged := OfferReadback.ofChecked i physical source
    let actual := GraphRealization.decode input next tree
    match h : reinstall actual next.templates with
    | .error why => throw (IO.userError why)
    | .ok q =>
      have same : q = i.winner.a.candidate := Except.ok.inj (h.symm.trans staged.files.installed)
      have _published : PreservesPublicExports s.before.modules s.installed q := same.symm ▸ staged.publicExports
      let link := i.winner.a.pair.after
      let exports ← IO.ofExcept (EntryExports.resolve entry link.linked)
      let some addr := exports.lookup "pair" | throw (IO.userError "missing original export")
      for runner in [runProgram w d, Machine.runProgram w d] do
        let .ok () st := runner referenceFuel q | throw (IO.userError "staged program did not finish")
        let some (.obj id) := (st.cellAt addr).bind Binding.value | throw (IO.userError "missing public array")
        let some arr := st.objAt id | throw (IO.userError "missing array object")
        let expected := if capture then Val.host Object.definePropertyHandle else .num 7
        unless arr.props.lookup (.str "0") == some (.data (.bool true) true true true) &&
            arr.props.lookup (.str "1") == some (.data expected true true true) do
          throw (IO.userError "wrong exported pair")
      let path := tree.directory / "key.mjs"
      let text ← IO.FS.readFile path
      let edited := text.replace "true" "false"
      if edited == text then throw (IO.userError s!"missing key initializer: {text}")
      IO.FS.writeFile path edited
      let reread ← loadModule path
      let some written := reread.writtenImports | throw (IO.userError "missing import report")
      let stale := { tree with
        files := tree.files.insert "key.mjs" reread.program
        writtenImports := tree.writtenImports.insert "key.mjs" written}
      let .error reason := GraphRealization.check input initial next stale | throw (IO.userError "accepted stale key")
      IO.println s!"retained={capture}; both runners at {referenceFuel}; stale file: {reason}"
      return .error reason
  let .error why := verdict | throw (IO.userError "unexpected promotion")
  unless why.contains "differ" && !(← out.pathExists) do throw (IO.userError why)

public def main : IO Unit := do
  for capture in [false, true] do IO.FS.withTempDir fun root => exercise root capture

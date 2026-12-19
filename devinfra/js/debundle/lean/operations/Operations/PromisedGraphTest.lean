module

import Operations.PromisedReadback
import Operations.StartupTransfer
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles BatchSelection

private def exercise (root : System.FilePath) (modified : Bool) : IO Unit := do
  let entry := "entry.mjs"
  let tail := if modified then "Object.defineProperty = null;" else ""
  let parsed ← IO.ofExcept (NativeJs.resolveSource ("const table = Object.defineProperty; const key = true; const alias = table; export const pair = [key, alias];" ++ tail))
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let initial ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let table ← IO.ofExcept ((initial.apply (.move ⟨entry, "table.mjs", [0], .exact []⟩) []).mapError (·.reason))
  let s ← IO.ofExcept ((table.apply (.move ⟨entry, "key.mjs", [1], .exact []⟩) []).mapError (·.reason))
  let b : OfferTree.Batch := ⟨[], [⟨entry, "alias.mjs", [2], .exact ["table.mjs"]⟩], [], .checked⟩
  let decision := OfferTree.alternative (OfferTree.buildWith s b (OfferTree.promised s))
  let winner ← IO.ofExcept (decision.result.mapError (·.reason))
  unless winner.flag == modified && decision.path == (if modified then .offered else .full) do
    throw (IO.userError "unexpected winning plan")
  let ref := HostRef.property IntrinsicName.object "defineProperty"
  let effective := OfferTree.promises s winner.a
  let expected := if modified then (HostPromise.withoutReads [ref] s.promises).1 else s.promises
  unless effective == expected && (effective == s.promises) == !modified do
    throw (IO.userError "wrong winning assumptions")
  let step := PromisedGraph.install winner
  let next := step.next
  unless next.promises == [.ecmascript] && next.layout.moves.length == 3 do
    throw (IO.userError "lost original profile or earlier moves")
  let link ← IO.ofExcept next.layout.link
  let ids := (unitsOf link.linked).map (·.id)
  unless ids == (if modified then [0,1,2,3,4] else [1,0,2,3]) do throw (IO.userError s!"wrong winner: {ids}")
  unless next.layout.proof matches .behavioral .allOutcomes _ (.conditional _ _ _) do
    throw (IO.userError "missing saved conditional proof")
  let outputs ← next.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩ next.nodes
      part.file.source (some part.file.name) part.renames.display)
    pure ({programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames} : OutputPart)
  let original := winner.a.pair.before
  let d := next.startupDisplay
  let reference := ReferenceRun.of original next.promises (display := d)
  let w := (ReferenceRun.select original next.promises (referenceWorld next.promises)).1
  let ⟨admitted⟩ ← IO.ofExcept (ReferenceRun.select original next.promises (referenceWorld next.promises)).2
  let out := root / "out"
  let verdict ← certifyOutput (α := Unit) outputs out (root / "work") fun tree => do
    let ⟨physical⟩ ← IO.ofExcept (GraphRealization.check input initial next tree)
    have ⟨installed, _placement⟩ := StepReadback.filesOfChecked step winner.seen physical
    let actual := GraphRealization.decode input next tree
    match h : reinstall actual next.templates with
    | .error why => throw (IO.userError why)
    | .ok q =>
      have same : q = winner.a.candidate := Except.ok.inj (h.symm.trans installed)
      have _published : PreservesPublicExports s.before.modules s.installed q := same.symm ▸ (PromisedGraph.exactFor winner).publicExports
      let link := winner.a.pair.after
      let exports ← IO.ofExcept (EntryExports.resolve entry link.linked)
      let some addr := exports.lookup "pair" | throw (IO.userError "missing original export")
      if modified then
        let .error why := reference.certificate | throw (IO.userError "normal source despite host write")
        unless why.contains "schedule position 4" && why.contains "a property of host value %Object% is written" do
          throw (IO.userError why)
        let .error "machine startup did not complete normally" := next.checkSavedStartup admitted step.exactLevel |
          throw (IO.userError "saved startup did not preserve the non-normal outcome")
        for runner in [runProgram w d, Machine.runProgram w d] do
          for program in [s.installed, q] do
            let .unknown _ _ := runner referenceFuel program | throw (IO.userError "lost host-write stop")
      else
        let ⟨source⟩ ← IO.ofExcept reference.certificate
        have _strict := PromisedGraph.staged winner physical source
        let _ ← IO.ofExcept (next.checkSavedStartup source.1 step.exactLevel)
        for runner in [runProgram w d, Machine.runProgram w d] do
          let .ok () st := runner referenceFuel q | throw (IO.userError "staged program did not finish")
          let some (.obj id) := (st.cellAt addr).bind Binding.value | throw (IO.userError "missing public array")
          let some arr := st.objAt id | throw (IO.userError "missing array object")
          let expected := Val.host Object.definePropertyHandle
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
      IO.println s!"write={modified}, retained={winner.flag}, ids={ids}; both runners at {referenceFuel}; stale file: {reason}"
      return .error reason
  let .error why := verdict | throw (IO.userError "unexpected promotion")
  unless why.contains "differ" && !(← out.pathExists) do throw (IO.userError why)

public def main : IO Unit := do
  for modified in [false, true] do IO.FS.withTempDir fun root => exercise root modified

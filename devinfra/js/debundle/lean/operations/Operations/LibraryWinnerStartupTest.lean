module

import Operations.OfferReadback
import Operations.LibraryBatch
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles BatchSelection

private def propose (s : GraphState) (existing : List String) (op : Operation) :
    IO ((b : OfferTree.Batch) × OfferTree.Decision (OfferTree.Accepted s b)) := do
  let .batch moves rows order := op | throw (IO.userError "expected atomic batch")
  let b : OfferTree.Batch := ⟨existing, moves, rows, order⟩
  return ⟨b, OfferTree.alternative (OfferTree.build s b)⟩

private def checkWinner (files : GraphInput) (s : GraphState) {b} (w : OfferTree.Accepted s b)
    (count : Nat) : IO Unit := do
  let i := OfferGraph.install w
  let next := i.step.next
  let d := next.startupDisplay
  let original := w.a.pair.before
  let base := referenceWorld next.promises
  let selected := ReferenceRun.select original next.promises base
  let ⟨_admitted⟩ ← IO.ofExcept (selected.2.mapError ("source world admission: " ++ ·))
  let ref := ReferenceRun.of original next.promises base d
  IO.println s!"source={(ref.toJson (fun _ => none)).compress} fuel={referenceFuel} displayEntries={d.length}"
  let ⟨source⟩ ← IO.ofExcept (ref.certificate.mapError ("source startup: " ++ ·))
  let atWinner := source.transfer (w.cert.motion.checkpoint selected.1 d referenceFuel)
  have _normal := atWinner.normal
  unless next.startupUnits == s.startupUnits && next.startupUnits.length == count do
    throw (IO.userError "unexpected startup rows")
  match Machine.runProgram selected.1 d referenceFuel next.layout.installed with
  | .ok () _ => IO.println s!"installed winner: normal after FIFO, same fuel={referenceFuel}, rows={count}"
  | _ => throw (IO.userError "installed target machine did not complete in the selected source world")
  let outputs ← next.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩ next.nodes
      part.file.source (some part.file.name) part.renames.display)
    pure ({programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames} : OutputPart)
  IO.FS.withTempDir fun root => do
    let result ← certifyOutput outputs (root / "out") (root / "work") fun tree => do
      let ⟨physical⟩ ← IO.ofExcept ((GraphRealization.check files s next tree).mapError ("physical readback: " ++ ·))
      have staged := OfferReadback.ofChecked i physical source
      have _machine := staged.machine.normal
      have _evaluator := staged.evaluator
      have _installation := staged.files.installed
      return .ok tree.files.size
    let n ← IO.ofExcept result
    unless n == next.checked.program.modules.length do throw (IO.userError "wrong number of staged files")
    IO.println s!"staged modules={n}; decoded installation, placement, exports and startup checked"

public def main (args : List String) : IO Unit := do
  let name :: entry :: spec :: rename :: n :: promises := args | throw (IO.userError "expected library")
  unless name == "d3_polygon" || name == "yaml" do throw (IO.userError "no reference world configured for library")
  let some count := n.toNat? | throw (IO.userError "expected row count")
  let ps ← IO.ofExcept (promises.mapM HostPromise.ofId)
  let input ← LibraryBatch.load entry spec (rename == "true") ps
  let s := input.initial
  let ⟨_, ordinary⟩ ← propose s input.existing (Resolved.Step.batch input.steps)
  match ordinary.result with
  | .ok w =>
    unless name == "d3_polygon" && ordinary.path == .full && !w.flag do throw (IO.userError "unexpected plain winner")
    IO.println s!"{name}: ordinary plain, promises={promises}"
    checkWinner input.files s w count
  | .error why =>
    unless name == "yaml" && ordinary.path == .equalOrder && why.reason == "conflicting schedule" do
      throw (IO.userError s!"unexpected ordinary refusal: {why.reason}")
    let some (step, _) := Resolved.sourceOrder? s input.existing [input.chunk] input.steps
      | throw (IO.userError "no source-order proposal")
    let ⟨_, ordered⟩ ← propose s input.existing (Resolved.Step.batch [step])
    let w ← IO.ofExcept (ordered.result.mapError (·.reason))
    unless ordered.path == .full && !w.flag do throw (IO.userError "unexpected source-order winner")
    IO.println s!"{name}: ordinary equal-order refusal then source-order plain, promises={promises}"
    checkWinner input.files s w count

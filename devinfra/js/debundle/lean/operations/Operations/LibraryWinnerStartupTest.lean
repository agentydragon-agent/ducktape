module

import Operations.OfferReadback
import Operations.LibraryBatch
import Operations.FreshGlobal
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles BatchSelection

private structure ReferenceOptions where
  host : HostPromises := {}
  realm : Option ErrorRealmSnapshot := none
  compile : Bool := false
  fresh : List String := []
  absent : List String := []

private def options (o : ReferenceOptions) : List String → Except String ReferenceOptions
  | [] => pure o
  | "--host-promise" :: id :: rest => do options {o with host := ← o.host.add (← HostPromise.ofId id)} rest
  | "--reference-error-realm" :: "node" :: rest => options {o with realm := some .node} rest
  | "--reference-string-compilation" :: rest => options {o with compile := true} rest
  | "--reference-fresh-global" :: key :: rest => options {o with fresh := o.fresh ++ [key]} rest
  | "--reference-absent-global" :: key :: rest => options {o with absent := o.absent ++ [key]} rest
  | other => throw s!"unsupported comparison flags: {other}"

private def ReferenceOptions.world (o : ReferenceOptions) : World :=
  let base := referenceWorld o.host.given o.realm o.compile
  if o.fresh.isEmpty && o.absent.isEmpty then base else FreshGlobal.without (FreshGlobal.world base o.fresh) o.absent

private def propose (s : GraphState) (existing : List String) (op : Operation) :
    IO ((b : OfferTree.Batch) × OfferTree.Decision (OfferTree.Accepted s b)) := do
  let .batch moves rows order := op | throw (IO.userError "expected atomic batch")
  let b : OfferTree.Batch := ⟨existing, moves, rows, order⟩
  return ⟨b, OfferTree.alternative (OfferTree.build s b)⟩

private def checkWinner (files : GraphInput) (s : GraphState) {b} (w : OfferTree.Accepted s b)
    (count : Nat) (base : World) : IO Unit := do
  let i := OfferGraph.install w
  let next := i.step.next
  let d := next.startupDisplay
  let original := w.a.pair.before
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
  IO.println "emitting winning parts for staged readback"
  let outputs ← next.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩ next.nodes
      part.file.source (some part.file.name) part.renames.display)
    pure ({programs, source := part.file.source, sourceNodes := part.file.nodes, renames := part.renames} : OutputPart)
  IO.FS.withTempDir fun root => do
    IO.println "checking printed and reread files"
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
  let name :: entry :: spec :: rename :: n :: flags := args | throw (IO.userError "expected library")
  let reference ← IO.ofExcept (options {} flags)
  let reorder := name == "yaml" || name == "zod"
  let some count := n.toNat? | throw (IO.userError "expected row count")
  let ps := reference.host.given
  let input ← LibraryBatch.load entry spec (rename == "true") ps
  let s := input.initial
  let ⟨_, ordinary⟩ ← propose s input.existing (Resolved.Step.batch input.steps)
  match ordinary.result with
  | .ok w =>
    unless !reorder && ordinary.path == .full && !w.flag do throw (IO.userError "unexpected plain winner")
    IO.println s!"{name}: ordinary plain, reference flags={flags}"
    checkWinner input.files s w count reference.world
  | .error why =>
    unless reorder && ordinary.path == .equalOrder && why.reason == "conflicting schedule" do
      throw (IO.userError s!"unexpected ordinary refusal: {why.reason}")
    let some (step, _) := Resolved.sourceOrder? s input.existing [input.chunk] input.steps
      | throw (IO.userError "no source-order proposal")
    let ⟨_, ordered⟩ ← propose s input.existing (Resolved.Step.batch [step])
    let w ← IO.ofExcept (ordered.result.mapError (·.reason))
    unless ordered.path == .full && !w.flag do throw (IO.userError "unexpected source-order winner")
    IO.println s!"{name}: ordinary equal-order refusal then source-order plain, reference flags={flags}"
    checkWinner input.files s w count reference.world

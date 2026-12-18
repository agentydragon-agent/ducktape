module

import Operations.ExactBatchRow
import Operations.SelectorRealization
import Operations.SlicePlacement
import Hash.Sha256.Fast
import Hash.Sha256.Hex
import NativeJs.Input

open EsmSplit EsmSplit.Approaches.Operations
open Resolved SelectorReadback SelectorRealization ModuleFiles

private def entry := "entry.mjs"

private def pin (path binding readable : String) : SelectorCandidates.ModuleSpec :=
  { path, spec := { members := #[{ name := some readable, binding := { name := binding } }] } }

/-- Exercise the printer and independent parser before deciding publication. -/
private def stage (root : System.FilePath) (label : String) (author : GraphState)
    (verify : Readback → IO (Except String Unit)) : IO (Except String Unit) := do
  let parts ← author.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  certifyOutput parts (root / label) (root / "work") verify

/-- Invoke the production callback with a successful logical-program
comparison. The physical checker must still validate the staged files. -/
private def gate {ps input initial existing mode}
    (initialized : GraphState.init ps entry input = .ok initial)
    (route : NamedSlices.Routed input) (attempts : List Move)
    (run : Selection initial existing mode) (failed : SelectorCoverage.Refusals run)
    (plan : Plan run facts true) (tree : Readback) : Except String Unit := do
  let chosen := route.checked
  let ⟨covered⟩ ← SelectorCoverage.check [chosen] [] attempts run failed
  let ⟨agree⟩ ← SelectorReadback.check [chosen.chunk] run.moves
    (operations mode run.steps.toList) plan.names.state
  if kept : SelectorResolution.retained [chosen] run.moves = true then
    let ⟨proof⟩ ← SelectorRealization.stage initialized plan covered agree kept tree _ rfl
    let ⟨delivered⟩ ← NamedSlices.deliver [route] proof
    have _installed := delivered.staged.installed
    return ()
  throw "wrong selector"

/-- The source-order retry may change a *derived* entry list. It must still
pass the import-only module's explicit row on the selected physical layout. -/
private def preferredOrder (root : System.FilePath) : IO Unit := do
  let side := "side.mjs"
  let dep := "dep.mjs"
  let a := "main/a.mjs"
  let b := "main/b.mjs"
  let sources := [(entry, "import './side.mjs'; const a=1; const b=2; export {a,b};"),
    (side, "import './dep.mjs';"), (dep, "export const tag=0;")]
  let input ← IO.ofExcept <| sources.foldlM (init := ({} : GraphInput)) fun graph (file, source) => do
    let parsed ← NativeJs.resolveSource source
    graph.push (← GraphModule.fromAST file parsed.program)
  let current ← IO.ofExcept (GraphState.init [.ecmascript] entry input)
  let select := fun (file chunk : String) (owners : Array SelectorCandidates.ModuleSpec) chunkImports => do
    let some (src, _, _) := input.files.find? (·.1.name == file) | throw (IO.userError file)
    let origin ← IO.ofExcept (SelectorResolution.certifyWithOrigins input file {
      chunk, program := src.ast, modules := owners, importOrder := owners.map (·.path), chunkImports
      sourceSha256 := some (Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 src.source.toUTF8)) })
    return origin.checked.chunk
  let main ← select entry "main" #[pin "b" "b" "b", pin "a" "a" "a"] none
  let importer ← select side "side" #[] (some #[.chunk "dep"])
  let chunks := [main, importer]
  let steps ← IO.ofExcept (Resolved.steps input chunks [⟨"dep", dep⟩] [])
  let read := ExactBatchRow.requests
  match applied : current.apply (Step.batch steps) [] with
  | .error why => throw (IO.userError why.reason)
  | .ok direct =>
    let ⟨order, row⟩ ← IO.ofExcept (ExactBatchRow.check applied entry)
    let ⟨providers, only⟩ ← IO.ofExcept (ExactBatchRow.check applied side)
    unless order == [side,b,a] && providers == [dep] && direct.startupUnits != current.startupUnits do
      throw (IO.userError s!"unexpected direct order: {order}, {providers}")
    IO.ofExcept (← stage root "direct" direct fun tree => pure <| do
      let ⟨physical⟩ ← GraphRealization.check input current direct tree
      have _entry := row.down.readback physical
      have _side := only.down.readback physical
      return ())
    let (preferred, _) ← IO.ofExcept ((executePreferred current [] false chunks steps).mapError (·.refusal.reason))
    unless preferred.state.startupUnits == current.startupUnits &&
        read preferred.state.checked.program entry == some [side,a,b] &&
        read preferred.state.checked.program side == some [dep] do
      throw (IO.userError "preferred plan did not restore current startup order or changed explicit imports")
    -- On the *next* operation the current graph already has the opposite
    -- entry order. A selector proposal computed for the baseline is stale.
    let bad : List Step := [⟨[], [(side,[dep])]⟩, ⟨[], [(side,[])]⟩]
    let .error why := direct.apply (Step.batch bad) [] | throw (IO.userError "ignored final empty row")
    unless why.kind == .importList && why.reason.contains "missing dep.mjs" do throw (IO.userError why.reason)
    let fixed := bad.reverse
    match corrected : direct.apply (Step.batch fixed) [] with
    | .error why => throw (IO.userError why.reason)
    | .ok next =>
      let ⟨kept, _⟩ ← IO.ofExcept (ExactBatchRow.check corrected side)
      unless kept == [dep] && next.startupUnits == direct.startupUnits &&
          next.startupUnits != current.startupUnits do throw (IO.userError "used baseline order on correction")
    -- The production preserve-order path infers its own rows. An explicit
    -- row and a move cannot bypass this precondition to reach motion checking.
    let phase : List MoveOperation := [⟨dep,"tag.mjs",[0],.exact []⟩]
    let .error refused := direct.apply (.batch phase [(side,[dep])] .preserve) [] |
      throw (IO.userError "preserve mode accepted an explicit row")
    unless refused.reason.contains "no declared import lists" do throw (IO.userError refused.reason)
    match accepted : direct.apply (.batch phase [] .preserve) [] with
    | .error why => throw (IO.userError why.reason)
    | .ok next =>
      have _same : next.startupUnits = direct.startupUnits :=
        (GraphState.applyBatch_preservesOrder accepted).1
      unless next.startupUnits != current.startupUnits &&
          read next.checked.program side == some [dep] do
        throw (IO.userError "phase did not keep the current schedule and existing import-only row")
      pure ()


private def sharedDeclaration (root : System.FilePath) : IO Unit := do
  let source := "const {x:a, y:b} = {x:1, y:2}; export const result = a + b;"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let input ← IO.ofExcept (({} : GraphInput).push (← IO.ofExcept (GraphModule.fromAST entry parsed.program)))
  let digest := Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 source.toUTF8)
  let a := pin "pair" "a" "first"
  let b := pin "pair" "b" "second"
  let both := { a with spec := { a.spec with members := a.spec.members ++ b.spec.members } }
  let resolve := fun spec => IO.ofExcept ((SelectorOutput.resolveChunkWithDiagnostics
    { chunk := "main", program := parsed.program, modules := #[spec], importOrder := #["pair"],
      sourceSha256 := some digest }).mapError (·.reason))
  let (single, receipt) ← resolve a
  let (placement, bothReceipt) ← resolve both
  let chunk : ChunkPlacement := { chunk := "main", file := entry, placement }
  let chosen ← IO.ofExcept (SelectorResolution.certify input #[both] chunk bothReceipt)
  let checkSingle := fun candidate =>
    SelectorResolution.certify input #[a] { chunk with placement := candidate } receipt
  let _ ← IO.ofExcept (checkSingle single)
  -- The same ordinal and owner are valid for a alone. The second readable
  -- name must not travel with the unit unless requested too.
  let repeated := { single with members := single.members.map fun names => names ++ names }
  for extra in [placement, repeated] do
    let .error why := checkSingle extra | throw (IO.userError "accepted an extra alias on a claimed unit")
    unless why.contains "resolved members" do throw (IO.userError why)
  let steps ← IO.ofExcept (Resolved.steps input [chunk] [] [])
  match initialized : GraphState.init [] entry input with
  | .error why => throw (IO.userError why)
  | .ok initial =>
    let (run, _) ← IO.ofExcept ((execute initial [] false steps).mapError (·.refusal.reason))
    let plan ← IO.ofExcept ((planEdits run facts true false).mapError (·.2.reason))
    let staged := gate initialized (.plain chosen) (steps.flatMap (·.moves)) run (SelectorCoverage.noneRefused run) plan
    IO.ofExcept (← stage root "pair" plan.names.state (fun tree => pure (staged tree)))
    let printed ← IO.FS.readFile (root / "pair" / "main/pair.mjs")
    unless printed.contains "first" && printed.contains "second" do
      throw (IO.userError "missing authorized aliases on the same unit")

private def splitGate (root : System.FilePath) : IO Unit := do
  let source := "function h(x){return x+1} const earlier=3; export const mid=40; export function read(){return h(mid)} const spare=2;"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let input ← IO.ofExcept (({} : GraphInput).push (← IO.ofExcept (GraphModule.fromAST entry parsed.program)))
  let a := pin "api" "read" "read"
  let owner := { a with spec := { a.spec with privateHelpers := true } }
  let spec : SelectorCandidates.ChunkProgram :=
    { chunk := "main", program := parsed.program, modules := #[owner, pin "other" "mid" "mid"],
      importOrder := #["other","api","rest"], mode := .catchallIntervals "rest",
      sourceSha256 := some (Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 source.toUTF8)) }
  let origin ← IO.ofExcept (SelectorResolution.certifyWithOrigins input entry spec)
  let old := origin.checked
  let child := "api-part-0"
  let projected ← IO.ofExcept (NamedSlices.project origin ["api"])
  let chunk := projected.checked.chunk
  let some routes := projected.slices | throw (IO.userError "missing slices")
  if (NamedSlices.projectSlices origin ["api"] (routes.filter (·.physicalOwner != child))).isOk then
    throw (IO.userError "lost an inferred route after proposal")
  let logical := fun (key : String) => (routes.find? (·.physicalOwner == key)).map (·.logicalOwner)
  unless logical child == some "api" && logical "rest-part-4" == some "rest" do
    throw (IO.userError "incorrect logical route")
  if (SelectorResolution.certify input old.modules chunk old.receipt).isOk then
    throw (IO.userError "accepted unmoved helper pin")
  let steps ← IO.ofExcept (Resolved.steps input [chunk] [] [])
  let attempts := steps.flatMap (·.moves)
  match initialized : GraphState.init [] entry input with
  | .error why => throw (IO.userError why)
  | .ok initial =>
    let (run, _) ← IO.ofExcept ((executePreferred initial [] false [chunk] steps).mapError (·.refusal.reason))
    let plan ← IO.ofExcept ((planEdits run facts true false).mapError (·.2.reason))
    let verify := fun claims => gate initialized claims attempts run (SelectorCoverage.noneRefused run) plan
    IO.ofExcept (← stage root "split" plan.names.state fun tree => do
      IO.ofExcept (verify projected tree)
      if (verify (.plain old) tree).isOk then throw (IO.userError "unprojected owner passed")
      let path := moduleTarget entry "main" child
      let empty ← IO.ofExcept (NativeJs.resolveSource "")
      if (verify projected {tree with files := tree.files.insert path empty.program}).isOk then
        throw (IO.userError "lost helper passed")
      return .ok ())

private def suite (root : System.FilePath) : IO Unit := do
  preferredOrder root
  splitGate root
  sharedDeclaration root
  let source := "const a = 7; const b = 7; function tag(strings) { return 1; } export const result = a + b + tag`x`;"
  let modules := #[pin "left" "a" "first", pin "right" "b" "second"]
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let input ← IO.ofExcept (({} : GraphInput).push (← IO.ofExcept (GraphModule.fromAST entry parsed.program)))
  let digest := Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 source.toUTF8)
  let (placement, receipt) ← IO.ofExcept ((SelectorOutput.resolveChunkWithDiagnostics
    { chunk := "main", program := parsed.program, modules, importOrder := modules.map (·.path),
      sourceSha256 := some digest }).mapError (·.reason))
  let chunk : ChunkPlacement := { chunk := "main", file := entry, placement }
  let chosen ← IO.ofExcept (SelectorResolution.certify input modules chunk receipt)
  let steps ← IO.ofExcept (Resolved.steps input [chunk] [] [])
  let attempts := steps.flatMap (·.moves)
  match initialized : GraphState.init [] entry input with
  | .error why => throw (IO.userError why)
  | .ok initial =>
    let (run, _) ← IO.ofExcept ((execute initial [] false steps).mapError (·.refusal.reason))
    let edits ← IO.ofExcept ((edit run).mapError (·.reason))
    let plan ← IO.ofExcept ((planEdits run facts true false).mapError (·.2.reason))
    let staged := gate initialized (.plain chosen) attempts run (SelectorCoverage.noneRefused run) plan
    let strict := SelectorRealization.check initialized [chosen] [] attempts run
      (SelectorCoverage.noneRefused run) edits
    IO.ofExcept (← stage root "all" edits.state fun tree => do
      let ⟨proof⟩ ← IO.ofExcept (strict tree)
      IO.ofExcept (staged tree)
      have _once := proof.once
      -- The old name restores to the same identity as its alias. Reject the
      -- stale spelling on the physical side, before trusting restoration.
      let path := "main/left.mjs"
      let printed ← IO.FS.readFile (tree.directory / path)
      unless printed.contains "first" do throw (IO.userError "missing physical alias")
      let stale ← IO.ofExcept (NativeJs.resolveSource (printed.replace "first" "a"))
      let tampered := { tree with files := tree.files.insert path stale.program }
      if (staged tampered).isOk then throw (IO.userError "accepted stale physical spelling")
      let changed ← IO.ofExcept (NativeJs.resolveSource (printed.replace "7" "8"))
      if (staged { tree with files := tree.files.insert path changed.program }).isOk then
        throw (IO.userError "accepted a changed physical body")
      let raw ← IO.ofExcept (GraphRealization.decode input edits.state tree)
      let installed ← IO.ofExcept (CoreJS.LinkedInput.installTemplates raw edits.state.templates)
      unless installed.modules.length == raw.modules.length + 1 do
        throw (IO.userError "expected live template provider")
      return .ok ())
    -- A different alias accepted by the ordinary rename checker and printed
    -- correctly for its own graph is still wrong for the authored selector.
    let [a, b] := renames run.moves | throw (IO.userError "expected two aliases")
    let mislabeled ← IO.ofExcept (([{ a with owner := b.owner }, b].foldlM Names.push
      (unchanged run.state facts (renameClaims (renames run.moves)))).mapError (·.reason))
    let stale ← stage root "label" mislabeled.state fun tree => do
      IO.ofExcept (staged tree)
      pure ((SelectorRealization.check initialized [chosen] [] attempts run
        (SelectorCoverage.noneRefused run) mislabeled tree).map fun _ => ())
    unless (stale matches .error "unexpected rename log") && !(← (root / "label").pathExists) do
      throw (IO.userError "accepted stale owner label with unchanged operation")
    let changed := { a with operation := { a.operation with to := "other" } }
    let wrong ← IO.ofExcept (([changed, b].foldlM Names.push
      (unchanged run.state facts (renameClaims (renames run.moves)))).mapError (·.reason))
    let bad ← stage root "changed" wrong.state fun tree => do
      let _ ← IO.ofExcept (GraphRealization.check input initial wrong.state tree)
      if (strict tree).isOk then throw (IO.userError "changed physical alias passed")
      pure ((SelectorRealization.check initialized [chosen] [] attempts run
        (SelectorCoverage.noneRefused run) wrong tree).map fun _ => ())
    unless (bad matches .error "unexpected rename log") && !(← (root / "changed").pathExists) do
      throw (IO.userError "accepted a different alias plan")
    -- Refuse a missing provider, then rebuild the remaining imports.
    let retry := { chunk with placement := { placement with imports := [("left", [.module "missing"])] } }
    let chosen ← IO.ofExcept (SelectorResolution.certify input modules retry receipt)
    let requests ← IO.ofExcept (Resolved.steps input [retry] [] [])
    let attempts := requests.flatMap (·.moves)
    let [first, _] := requests | throw (IO.userError "expected two steps")
    let start := empty initial []
    let [remaining] ← IO.ofExcept (Resolved.steps input [retry] [] [⟨"main", "left"⟩]) |
      throw (IO.userError "expected one remaining step")
    match refused : start.push first with
    | .ok _ => throw (IO.userError "accepted missing provider")
    | .error _ =>
      match kept : start.push remaining with
      | .error why => throw (IO.userError why.reason)
      | .ok subset =>
        let failed := ((SelectorCoverage.noneRefused start).record refused).advance kept
        let survivor ← IO.ofExcept ((edit subset).mapError (·.reason))
        let selected ← IO.ofExcept ((planEdits subset facts true true).mapError (·.2.reason))
        let stagedSubset := gate initialized (.plain chosen) attempts subset failed selected
        let verify := SelectorRealization.check initialized [chosen] [] attempts subset failed survivor
        IO.ofExcept (← stage root "subset" survivor.state fun tree => do
          IO.ofExcept (stagedSubset tree)
          let ⟨proof⟩ ← IO.ofExcept (verify tree)
          have _disjoint : ∀ m ∈ failed.moves, SelectorCoverage.key m ∉ subset.moves.map SelectorCoverage.key :=
            fun _ mem => proof.noLeak mem
          return .ok ())
        let leak ← stage root "leak" edits.state fun tree => do
          let _ ← IO.ofExcept (strict tree)
          return stagedSubset tree
        if leak.isOk || (← (root / "leak").pathExists) then
          throw (IO.userError "published output including the refused owner")

public def main : IO Unit :=
  IO.FS.withTempDir suite

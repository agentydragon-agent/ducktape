module

import Operations.Graph
import Operations.GraphRealization
import Operations.GraphTrace
import Operations.RegistrationReadback
import Operations.StartupTransfer
import EsmSplit.CoreJS.ConstructedOutput
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private abbrev host (fail : Bool) : World where
  σ := List String
  init := []
  step := fun _ _ _ s => (.unknown "unexpected primitive", s)
  hostRef := fun
    | .binding "register", s => some (.identity "register", s)
    | _, _ => none
  talk := fun
    | .host "register" (.prim .undef) [.handle k] false, s =>
      (.call (.handle k) (.prim .undef) [.prim (.bool true)], s ++ ["register"])
    | .value (.prim (.bool true)), s =>
      if fail then (.throw (.prim (.str "failed")), s ++ ["throw"])
      else (.done (.prim (.bool true)), s ++ ["return"])
    | .threw _, s => (.done (.prim (.bool false)), s ++ ["callback threw"])
    | _, s => (.unknown "unexpected reply", s)

private def stage : IO (GraphInput × GraphState) := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource (
    "export let live = false; export function write(next) { live = next; return live; } " ++
    "function reader(next) { return write(next); } const saved = register; " ++
    "var flag = undefined; export const result = saved(reader); export const seen = live;"))
  let entry := "entry.mjs"
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let initial ← IO.ofExcept (GraphState.init [] entry input)
  let moves : List MoveOperation := [
    ⟨entry, "writer.mjs", [0, 1], .exact []⟩,
    ⟨entry, "callback.mjs", [2, 3, 5], .exact ["writer.mjs"]⟩]
  let batch := Operation.batch moves [(entry, ["writer.mjs", "callback.mjs"])]
  let moved ← IO.ofExcept ((initial.apply batch []).mapError (·.reason))
  return (input, moved)

private def checkWrite (state : GraphState) {actual : Except String Program}
    (checked : state.Readback false actual)
    (strength : state.layout.strength = .allOutcomes) (empty : state.promises = [])
    (fail : Bool) : IO Unit := do
  let world := host fail
  let pair ← IO.ofExcept (checkProbePair state.installed state.layout.installed)
  match foundModule : state.before.modules.find? (·.name == state.entry) with
  | none => throw (IO.userError "missing original module")
  | some original =>
    have member := List.mem_of_find?_eq_some foundModule
    match resolved : EntryExports.resolve original.name pair.before.linked with
    | .error why => throw (IO.userError why)
    | .ok cells =>
      let some live := cells.lookup "live" | throw (IO.userError "no live export")
      let .isTrue found := (inferInstance : Decidable (("live", live) ∈ cells))
        | throw (IO.userError "missing public cell")
      let display := state.startupDisplay
      let schedule : CheckedSchedule state.promises state.installed state.layout.installed :=
        ⟨pair, state.layout.proof⟩
      let holds : Strength.Holds .allOutcomes (HostPromise.Worlds state.promises)
          state.installed state.layout.installed := strength ▸ state.layout.holds
      let admitted : HostPromise.Worlds state.promises world := by
        rw [empty]
        simp [HostPromise.Worlds]
      let ⟨checkpoint⟩ ← IO.ofExcept (checkBeforeJobs holds admitted
        (pair.before.forWorld world display) (pair.after.forWorld world display) 92 (some schedule))
      let verify (outcome : Except Val Unit) (final : State world)
          (run : Machine.runProgram true world display 100 state.installed = (match outcome with
            | .ok () => .ok () final
            | .error err => .throw err final)) : IO Unit := do
        if value : final.cellAt live = some ⟨some (.bool true), true⟩ then
          have source : RegistrationWrite state.installed display 100 original.name "live" live
              (.bool true) outcome final := ⟨⟨pair.before, cells, resolved, found⟩, run, value⟩
          let _write := checked.certified.registrationWrite pair.after member checkpoint source
          pure ()
        else throw (IO.userError "missing live write")
      match run : Machine.runProgram true world display 100 state.installed with
      | .ok () final => verify (.ok ()) final run
      | .throw err final => verify (.error err) final run
      | _ => throw (IO.userError "unexpected model stop")

private def corrupt (input : GraphInput) (state : GraphState)
    (printed : EsmSplit.ModuleFiles.Readback) (file : String) (edit : String → String) : IO Unit := do
  let text ← IO.FS.readFile (printed.directory / file)
  let changed := edit text
  if changed == text then throw (IO.userError s!"mutation missed {file}: {text}")
  let parsed ← IO.ofExcept (NativeJs.resolveSource changed)
  let tree := { printed with files := printed.files.insert file parsed.program }
  let wrong := GraphRealization.decode input state tree
  if (ConstructedOutput.checkDecodedOutput wrong state.checked.program).isOk ||
      (state.checkInstallation wrong).isOk then
    throw (IO.userError s!"accepted changed {file}")

private def stagedCrossing : IO Unit := do
  let (input, state) ← stage
  let .isTrue strength := (inferInstance : Decidable (state.layout.strength = .allOutcomes))
    | throw (IO.userError "the idempotent crossing lost exact placement")
  let .isTrue empty := (inferInstance : Decidable (state.promises = []))
    | throw (IO.userError "unexpected promises")
  let pair ← IO.ofExcept (checkProbePair state.installed state.layout.installed)
  let [live, writer, reader, saved, store, call, seen] := unitsOf pair.before.linked
    | throw (IO.userError "unexpected source schedule")
  unless (unitsOf pair.after.linked).map LinkedUnit.id ==
      [live, writer, reader, saved, call, store, seen].map LinkedUnit.id do
    throw (IO.userError "expected just the registration crossing")
  let checked := state.checked
  let mut outputParts : List EsmSplit.ModuleFiles.OutputPart := []
  for part in checked.parts do
    let programs ← IO.ofExcept (EsmSplit.ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      checked.nodes part.file.source (some part.file.name) part.renames.display)
    outputParts := outputParts ++ [{
      programs
      source := part.file.source
      sourceNodes := part.file.nodes
      constructorOffsets := part.file.constructorOffsets
      writtenImports := part.file.writtenImports
      standIn := part.standIn
      renames := part.renames
    }]
  IO.FS.withTempDir fun root => do
    let result ← EsmSplit.ModuleFiles.certifyOutput (α := Unit)
        outputParts (root / "out") (root / "work") fun printed => do
      IO.ofExcept (ConstructedOutput.checkNoWrittenImports printed.writtenImports)
      unless printed.files.size == 3 &&
          ["entry.mjs", "writer.mjs", "callback.mjs"].all (fun name => (printed.files.get? name).isSome) do
        throw (IO.userError "missing physical split")
      let actual := GraphRealization.decode input state printed
      let ⟨decoded⟩ ← IO.ofExcept (ConstructedOutput.checkDecodedOutput actual checked.program)
      let ⟨installed⟩ ← IO.ofExcept (state.checkInstallation actual)
      corrupt input state printed "writer.mjs" fun text =>
        (text.replace "live = next" "live = false").replace "return live" "return next"
      corrupt input state printed "entry.mjs" fun text =>
        text.replace "export {live," "export {seen as live,"
      have allowed : HostPromise.Worlds state.promises (host false) := by
        rw [empty]
        simp [HostPromise.Worlds]
      have holds : Strength.Holds .allOutcomes (HostPromise.Worlds state.promises)
          state.installed state.layout.installed := strength ▸ state.layout.holds
      let ⟨startup⟩ ← IO.ofExcept (checkWorldStartup state.startupDisplay holds allowed)
      have checkedFiles := state.readback (placementOnly := false) decoded installed (fun _ => startup)
      for fail in [false, true] do
        checkWrite state checkedFiles strength empty fail
      pure (.ok ())
    IO.ofExcept result

public def main : IO Unit := stagedCrossing

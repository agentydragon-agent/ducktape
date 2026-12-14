module

import Operations.Graph
import Operations.GraphRealization
import Operations.GraphTrace
import Operations.RegistrationReadback
import EsmSplit.CoreJS.ConstructedOutput
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import Operations.NormalExport
import Operations.RegistrationFrame
import EsmSplit.CoreJS.ExactProjectedSwap
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations
open EsmSplit.Approaches.Operations.RegistrationFrame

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
    | .value (.prim (.bool false)), s => (.done (.prim (.bool false)), s ++ ["false"])
    | .threw _, s => (.done (.prim (.bool false)), s ++ ["callback threw"])
    | _, s => (.unknown "unexpected reply", s)

-- Preserve decoder-assigned unit identities when exchanging the two declarations.
private def exchange (decl rhs : String) : IO (Program × Program) := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource (
    "export let live = false; export function write(next) { live = next; return live; } " ++
    "function reader(next) { return write(" ++ rhs ++ "); } " ++
    "const saved = register; " ++ decl ++ " export const result = saved(reader); " ++
    "export const seen = live;"))
  let file ← IO.ofExcept (GraphModule.fromAST "main.mjs" parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let graph ← IO.ofExcept (GraphState.init [] file.name input)
  let move : MoveOperation := ⟨file.name, "writer.mjs", [0, 1], .exact []⟩
  let split ← IO.ofExcept ((graph.apply (.move move) []).mapError (·.reason))
  let p := split.layout.installed
  let some m := p.modules.find? (·.name == file.name) | throw (IO.userError "missing callback module")
  let [reader, saved, pivot, call, seen] := m.body | throw (IO.userError "unexpected decoder units")
  let exchanged := { m with body := [reader, saved, call, pivot, seen] }
  return (p, { p with modules := p.modules.map fun part => if part.name == m.name then exchanged else part })

private def check {p q : Program} (pair : CheckedProbePair p q) : Option (Certificate p q) := do
  let [live, writer, reader, saved, pivot, call, seen] := unitsOf pair.before.linked | none
  check? pair [live, writer, reader, saved] pivot call [seen]

private def observe (p : Program) (fail : Bool) : IO Unit := do
  let some names := exports (host fail) p | throw (IO.userError "link failed")
  let some live := names.lookup "live" | throw (IO.userError "missing live")
  let some result := names.lookup "result" | throw (IO.userError "missing result")
  let some seen := names.lookup "seen" | throw (IO.userError "missing seen")
  let final ← match runProgram (host fail) [] 100 p with
    | .ok () t => do
      unless !fail && t.world.state == ["register", "return"] &&
          NormalExport.value t result == some (.bool true) && NormalExport.value t seen == some (.bool true) do
        throw (IO.userError "normal registration did not resume its suffix")
      pure t
    | .throw (.str "failed") t => do
      unless fail && t.world.state == ["register", "throw"] &&
          t.cellAt result == some ⟨none, false⟩ && t.cellAt seen == some ⟨none, false⟩ do
        throw (IO.userError "abrupt registration ran its suffix")
      pure t
    | _ => throw (IO.userError "registration did not reach a supported reply")
  unless NormalExport.value final live == some (.bool true) do
    throw (IO.userError "lost the callback write")
  match fromW (.handle 0) final with
  | .ok (.obj address) resolved =>
    match callFn 100 (.obj address) .undef [.bool false] resolved with
    | .ok (.bool false) t =>
      unless NormalExport.value t live == some (.bool false) do
        throw (IO.userError "the retained callback did not write live again")
    | _ => throw (IO.userError "retained call failed")
  | _ => throw (IO.userError "callback not retained")

private theorem admitted (w : World) : HostPromise.Worlds [] w := by simp [HostPromise.Worlds]

-- The Lean host supplies the register binding directly; the Node fixture
-- imports a concrete implementation with a switch for the second reply.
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
    (checked : state.Readback false actual) (strength : state.layout.strength = .allOutcomes)
    (empty : state.promises = []) (fail : Bool) : IO Unit := do
  let world := host fail
  have allowed : HostPromise.Worlds state.promises world := empty.symm ▸ admitted world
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
      let verify (outcome : Except Val Unit) (final : State world)
          (run : runProgram world display 100 state.installed = (match outcome with
            | .ok () => .ok () final
            | .error err => .throw err final)) : IO Unit := do
        if value : final.cellAt live = some ⟨some (.bool true), true⟩ then
          have source : RegistrationWrite state.installed display 100 original.name "live" live
              (.bool true) outcome final := ⟨⟨pair.before, cells, resolved, found⟩, run, value⟩
          let _write := checked.registrationWrite strength checked.installed pair.after member allowed source
          pure ()
        else throw (IO.userError "missing live write")
      match run : runProgram world display 100 state.installed with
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
      match normal : runProgram (host false) state.startupDisplay 100 state.installed with
      | .ok () final =>
        have allowed : HostPromise.Worlds state.promises (host false) := empty.symm ▸ admitted _
        have holds : Strength.Holds .allOutcomes (HostPromise.Worlds state.promises)
            state.installed state.layout.installed := strength ▸ state.layout.holds
        have startup : MatchedStartup state.promises state.installed state.layout.installed state.startupDisplay :=
          ⟨_, _, final, allowed, certifiedStartup holds allowed normal⟩
        have checkedFiles := state.readback (placementOnly := false) decoded installed (fun _ => startup)
        for fail in [false, true] do
          checkWrite state checkedFiles strength empty fail
          observe state.installed fail
          observe state.layout.installed fail
        pure (.ok ())
      | _ => throw (IO.userError "normal startup failed")
    IO.ofExcept result

private def numeric : IO Unit := do
  let decl := "var flag = 7;"
  let (p, q) ← exchange decl "next"
  let pair ← IO.ofExcept (checkProbePair p q)
  let some proof := check pair | throw (IO.userError "private numeric write rejected")
  let _normal := proof.normal
  for program in [p, q] do
    observe program false
    observe program true
  let failed := atThrow (w := host true) proof.cell (.str "failed")
  if early : failed (runProgram (host true) [] 100 p) = some (some proof.value) then
    if late : failed (runProgram (host true) [] 100 q) = some (some .undef) then
      if different : some proof.value ≠ some Val.undef then
        let _refuted := proof.notAllOutcomes (admitted (host true)) early late different
        pure ()
      else throw (IO.userError "numeric write was idempotent")
    else throw (IO.userError "delayed var was not undefined on throw")
  else throw (IO.userError "advanced var had no value on throw")
  let (a, b) ← exchange decl "flag === 7"
  let captured ← IO.ofExcept (checkProbePair a b)
  if (check captured).isSome then throw (IO.userError "numeric callback capture passed the frame check")
  let some _ := NormalExport.refute? (admitted (host false)) [] a b "live" 100
    | throw (IO.userError "captured var did not change live")

-- Run the linked prefix before resolving the helper's captured receiver.
-- The key is absent on both receivers; the inherited descriptor differs.
private def fieldCrossing (parent : String) (abrupt : Bool) : IO Unit := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource (
    "const parent = " ++ parent ++ "; const record = { __proto__: parent }; " ++
    "function label() { record.badge = 4; } var stamp = 7; label(); export const seen = stamp;"))
  let file ← IO.ofExcept (GraphModule.fromAST "fields.mjs" parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let graph ← IO.ofExcept (GraphState.init [] file.name input)
  let p := graph.installed
  let [m] := p.modules | throw (IO.userError "expected one module")
  let [base, obj, helper, pivot, call, seen] := m.body | throw (IO.userError "unexpected field units")
  let q := { p with modules := [{ m with body := [base, obj, helper, call, pivot, seen] }] }
  let pair ← IO.ofExcept (checkProbePair p q)
  let [base, obj, helper, pivot, call, seen] := unitsOf pair.before.linked
    | throw (IO.userError "unexpected field schedule")
  let pre := [base, obj, helper]
  let some c := check? pair pre pivot call [seen] | throw (IO.userError "private marker rejected")
  let initial := linkState World.probe [] c.ready
  let .ok _ s := runUnits 100 pre initial | throw (IO.userError "prefix did not reach the helper")
  let .ok (.obj fn) _ := readVar call.env "label" s | throw (IO.userError "missing helper")
  let some (.closure _ closed _) := (s.objAt fn).bind (·.code) | throw (IO.userError "missing closure")
  let field := liveField? s closed "record" "badge"
  if abrupt then
    if field.isSome || noStrand initial pre call 100 then
      throw (IO.userError "missed inherited setter")
    let failed := atThrow (w := World.probe) c.cell (.str "blocked")
    if early : failed (runProgram World.probe [] 100 p) = some (some c.value) then
      if late : failed (runProgram World.probe [] 100 q) = some (some .undef) then
        if different : some c.value ≠ some Val.undef then
          let _refuted := c.notAllOutcomes (admitted World.probe) early late different
          return
    throw (IO.userError "setter did not strand the write")
  let some checked := field | throw (IO.userError "open chain rejected")
  if settled : noStrand initial c.pre c.call 100 then
    let _exact := (c.runs World.probe [] 98).2 settled
    let .ok _ final := runProgram World.probe [] 100 q | throw (IO.userError "write did not return")
    let a := checked.receiver
    let some (.data (.num v) true true true) := (final.objAt a).bind (fun o => o.props.lookup (.str "badge"))
      | throw (IO.userError "not a data property")
    unless v == 4 do
      throw (IO.userError "missing own field")
  else throw (IO.userError "ordinary helper stopped")

public def main : IO Unit := do
  fieldCrossing "{}" false
  fieldCrossing "{ set badge(x) { throw \"blocked\"; } }" true
  numeric
  stagedCrossing
  let decl := "const flag = true;"
  let (p, q) ← exchange decl "next"
  let pair ← IO.ofExcept (checkProbePair p q)
  let some proof := check pair | throw (IO.userError "private frame rejected the decoded crossing")
  let _normal := proof.normal
  for program in [p, q] do
    observe program false
    observe program true
  let failed := atThrow (w := host true) proof.cell (.str "failed")
  if early : failed (runProgram (host true) [] 100 p) = some (some proof.value) then
    if late : failed (runProgram (host true) [] 100 q) = some none then
      let _refuted := proof.notAllOutcomes (admitted (host true)) early late (by simp)
      pure ()
    else throw (IO.userError "the delayed cell was not in TDZ at throw")
  else throw (IO.userError "the early cell did not hold the literal at throw")

  -- The callback now reads the private flag before writing live. The
  -- alternate schedule hits TDZ; the host catches it and returns false.
  let (unsafeEarly, unsafeLate) ← exchange decl "flag"
  let unsafePair ← IO.ofExcept (checkProbePair unsafeEarly unsafeLate)
  let [_, _, reader, _, pivot, _, _] := unitsOf unsafePair.before.linked
    | throw (IO.userError "unexpected capture schedule")
  if PrivateFrame.permits (pivot.id + 1) reader then
    throw (IO.userError "callback no longer captures the flag region")
  if (check unsafePair).isSome then throw (IO.userError "callback capture passed the frame check")
  let some mismatch := NormalExport.refute? (admitted (host false)) [] unsafeEarly unsafeLate "live" 100
    | throw (IO.userError "the captured flag did not distinguish live")
  unless mismatch.before == .bool true && mismatch.after == .bool false &&
      mismatch.right.world.state == ["register", "callback threw"] do
    throw (IO.userError "expected the early live write and late callback throw")

  -- A var initialized with its link-time value really does commute,
  -- including at low fuel and on the registration throw.
  let (a, b) ← exchange "var flag = undefined;" "next"
  let exactPair ← IO.ofExcept (checkProbePair a b)
  let some ⟨same⟩ := StateMatch.probe exactPair.before.ready exactPair.after.ready
    | throw (IO.userError "different hoists")
  let .ok ⟨runs⟩ := ExactProjectedSwap.checkSchedule exactPair.before.ready
      (unitsOf exactPair.before.linked) (unitsOf exactPair.after.linked)
    | throw (IO.userError "the idempotent crossing did not prove exact")
  let _all : ScheduleEquivalent .allOutcomes (HostPromise.Worlds []) a b := by
    intro w _ d n
    rw [run_after_link _ (exactPair.before.forWorld w d), run_after_link _ (exactPair.after.forWorld w d)]
    change runUnits _ _ (linkState w d exactPair.before.ready) =
      runUnits _ _ (linkState w d exactPair.after.ready)
    rw [← same]
    exact runs w d n
  for program in [a, b] do
    observe program false
    observe program true

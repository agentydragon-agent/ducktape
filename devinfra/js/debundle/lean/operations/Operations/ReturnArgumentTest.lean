module

import Operations.InlineArgumentCall
import Operations.LiveArgumentCall
import Operations.ReturnArgument
import Operations.SourceAllocation
import Operations.SourceEvidenceReplay
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS

private def entry := "entry.mjs"
private def target := "factory.mjs"

private def exported (linked : List (CoreJS.Module × Env)) (s : State World.probe)
    (name : String) : IO Val := do
  let some (m, env) := linked.find? (fun (m, _) => m.name == entry)
    | throw (IO.userError "missing entry")
  let some localName := m.exports.lookup name | throw (IO.userError s!"missing export {name}")
  let .ok value _ := readVar env localName s | throw (IO.userError s!"uninitialized {name}")
  return value

/-- Reconstruct the first factory allocation from the linked state in
the declaring unit's region. Compare to the actual export after startup,
including the capture; the other instance has the very same site. -/
private def origin {p tree} (cert : SourceReplayWorld.Certified p tree) (s : State World.probe)
    (program : Program) : IO String := do
  let .ok linked ready := link program (initialState World.probe program.regions p.final.startupDisplay)
    | throw (IO.userError "link failed")
  let some site := SourceAllocation.origin? cert 1 | throw (IO.userError "missing factory origin")
  let some (_, scope) := linked.find? (fun (_, env) => (env.vars.lookup "make").isSome)
    | throw (IO.userError "missing factory scope")
  let .ok (.obj fn) _ := readVar scope "make" ready | throw (IO.userError "missing factory")
  let some (id, _, _) := (unitsOf linked).find? (fun u => match u.stmt with
    | .decl .const "selected" _ => true
    | _ => false)
    | throw (IO.userError "missing allocation unit")
  let some allocation := SourceAllocation.allocate? site {ready with region := id + 1} fn (.num 7)
    | throw (IO.userError "factory allocation failed")
  let .obj receiver ← exported linked s "selected" | throw (IO.userError "missing receiver")
  let .obj other ← exported linked s "other" | throw (IO.userError "missing sibling")
  unless (allocation.observe? s receiver 20).isSome && (allocation.check? s other 20).isNone do
    throw (IO.userError "wrong allocation or capture")
  let .str (.text text) ← exported linked s "result" | throw (IO.userError "missing result")
  let .str (.text events) ← exported linked s "events" | throw (IO.userError "missing events")
  unless text.contains site.text do throw (IO.userError "missing checked spelling")
  return text ++ "|" ++ events

private def swap {p tree} (cert : SourceReplayWorld.Certified p tree) (program : Program)
    (checked : program = p.initial.installed ∨ program = cert.candidate) : IO (Res World.probe Unit) := do
  let .ok linked _ := link program (initialState World.probe program.regions p.final.startupDisplay)
    | throw (IO.userError "link failed")
  let rows := (List.range (unitsOf linked).length).filterMap (LiveArgumentOrigin.derive? cert checked 120)
  let some first := rows.find? (·.name == "selected") | throw (IO.userError "missing first witness")
  let some second := rows.find? (·.name == "other") | throw (IO.userError "missing second witness")
  unless first.origin.d.key == second.origin.d.key && first.allocation.addr != second.allocation.addr &&
      first.value != second.value do throw (IO.userError "expected distinct captures at one source site")
  let run := fun evidence => LiveClosureSource.run
    (LiveArgumentOrigin.invoke (c := cert) (program := program) evidence) p.final.startupDisplay 120 program
  let .unknown (.world "host function %Function.prototype.toString% is called") _ := run none
    | throw (IO.userError "stock accepted implicit source")
  -- The first call sees the temporary receiver. Its suffix restores the
  -- original before the returned call re-enters conversion.
  for (claims, phase, actual) in [([first], "p", second), ([second], "ps", first), ([], "p", second)] do
    let .unknown (.model "unverified live allocation") s := run (some claims)
      | throw (IO.userError "wrong provenance accepted")
    let events ← exported linked s "events"
    let active ← exported linked s "active"
    unless events == .str (.text phase) && active == .obj actual.allocation.addr &&
        actual.valid s actual.allocation.addr do throw (IO.userError "wrong refusal state")
  let full := run (some [second, first])
  let .ok () s := full | throw (IO.userError "valid allocations refused")
  let active ← exported linked s "active"
  unless active == .obj first.allocation.addr && first.valid s first.allocation.addr do
    throw (IO.userError "expected restored receiver")
  return full

/-- The alias holds the very same hoisted function, but through a different
cell. Both ordinary calls succeed; only the direct one has this provenance. -/
private def wrongCell {p tree} (cert : SourceReplayWorld.Certified p tree) (program : Program)
    (checked : program = p.initial.installed ∨ program = cert.candidate) : IO (Res World.probe Unit) := do
  let .ok linked ready := link program (initialState World.probe program.regions p.final.startupDisplay)
    | throw (IO.userError "link failed")
  let units := unitsOf linked
  let rows := (List.range units.length).filterMap (LiveArgumentOrigin.derive? cert checked 120)
  let [direct] := rows | throw (IO.userError "expected only the declared factory binding")
  let through := units.take (direct.index + 1)
  let .fuel := runUnits 5 through ready | throw (IO.userError "expected stock fuel exhaustion")
  unless (LiveArgumentOrigin.derive? cert checked 5 direct.index).isNone &&
      (LiveArgumentOrigin.derive? cert checked 6 direct.index).isSome do
    throw (IO.userError "wrong initializer fuel boundary")
  let i := units.findIdx fun u => match u.stmt with
    | .decl .const "viaAlias" _ => true
    | _ => false
  let some (_, .decl .const _ (.call (.var alias) [.num _]), env) := units[i]?
    | throw (IO.userError "missing alias call")
  let .ok () prior := runUnits 120 (units.take i) ready | throw (IO.userError "alias prefix failed")
  let .ok (.obj fn) _ := readVar env alias prior | throw (IO.userError "missing alias")
  unless direct.name == "direct" && fn == direct.hoist.fn &&
      env.vars.lookup alias != some direct.hoist.cell do throw (IO.userError "expected another cell for the same object")
  let result := runUnits 120 units ready
  let .ok () s := result | throw (IO.userError "stock alias call failed")
  let .obj a ← exported linked s "direct" | throw (IO.userError "missing direct instance")
  let .obj b ← exported linked s "viaAlias" | throw (IO.userError "missing alias instance")
  unless direct.valid s a && a != b do throw (IO.userError "unexpected instance identity")
  return result

private def inlineCall {p tree} (cert : SourceReplayWorld.Certified p tree) (program : Program)
    (checked : program = p.initial.installed ∨ program = cert.candidate) : IO (Res World.probe Unit) := do
  let .ok linked _ := link program (initialState World.probe program.regions p.final.startupDisplay)
    | throw (IO.userError "link failed")
  let index := (unitsOf linked).findIdx fun u => match u.stmt with
    | .decl .const "result" _ => true
    | _ => false
  let some first := InlineArgument.derive? cert checked 120 index 1
    | throw (IO.userError "missing inline argument")
  let some second := InlineArgument.derive? cert checked 120 index 2
    | throw (IO.userError "missing sibling")
  unless first.addr != second.addr && first.text == second.text do
    throw (IO.userError "expected distinct objects with identical text")
  let events ← exported linked first.before "events"
  unless events == .str "p" do throw (IO.userError "missing earlier effect")
  let run := InlineArgument.run cert program 120 index
  let .unknown (.world _) _ := run none | throw (IO.userError "expected stock stop")
  let .unknown (.model _) stopped := run (some second) | throw (IO.userError "wrong receiver accepted")
  let events ← exported linked stopped "events"
  unless events == .str "ps" do throw (IO.userError "wrong argument order")
  let result := run (some first)
  let .ok () s := result | throw (IO.userError "inline read failed")
  let text ← exported linked s "result"
  unless text == .str first.text do throw (IO.userError "wrong source")
  return result

private def inspect {p tree} (cert : SourceReplayWorld.Certified p tree)
    (control : String) : IO (Except String String) := do
  if control == "inline" then
    let a ← inlineCall cert p.initial.installed (.inl rfl)
    let b ← inlineCall cert cert.candidate (.inr rfl)
    let ⟨s, _, _⟩ ← IO.ofExcept (SourceEvidenceReplay.agree a b)
    let .ok linked _ := link cert.candidate (initialState World.probe cert.candidate.regions p.final.startupDisplay)
      | throw (IO.userError "link failed")
    let .str (.text result) ← exported linked s "result" | throw (IO.userError "missing result")
    let .str (.text events) ← exported linked s "events" | throw (IO.userError "missing events")
    return .ok (result ++ "|" ++ events)
  if control == "alias" then
    let a ← wrongCell cert p.initial.installed (.inl rfl)
    let b ← wrongCell cert cert.candidate (.inr rfl)
    let _ ← IO.ofExcept (SourceEvidenceReplay.agree a b)
    return .ok "alias"
  if control == "swap" then
    let a ← swap cert p.initial.installed (.inl rfl)
    let b ← swap cert cert.candidate (.inr rfl)
    let ⟨s, _, _⟩ ← IO.ofExcept (SourceEvidenceReplay.agree a b)
    return .ok (← origin cert s cert.candidate)
  let invoke := fun view => ReturnArgument.call (W := World.probe) (p := p) (tree := tree) (some view)
  let (a, b) ← IO.ofExcept (LiveClosureSource.replay cert.view 120 invoke)
  if control == "missing" then
    let (.unknown (.model "unverified ordinary callable source") _,
         .unknown (.model "unverified ordinary callable source") _) := (a,b)
      | throw (IO.userError "expected missing source refusal")
    return .error "missing"
  if control == "early" || control == "late" then
    let (.throw (.str (.text x)) s, .throw (.str (.text y)) t) := (a,b)
      | throw (IO.userError "missing abrupt completion")
    unless x == y && (StateMatch.probe s t).isSome do throw (IO.userError "different throws")
    let .ok linked _ := link cert.candidate (initialState World.probe cert.candidate.regions p.final.startupDisplay)
      | throw (IO.userError "link failed")
    let .str (.text events) ← exported linked t "events" | throw (IO.userError "missing effects")
    unless x == events do throw (IO.userError "continued after throw")
    return .error x
  let .unknown (.world "host function %Function.prototype.toString% is called") _ :=
      LiveClosureSource.run (ReturnArgument.call (p := p) (tree := tree) (W := World.probe) none)
        p.final.startupDisplay 120 cert.candidate | throw (IO.userError "expected stock refusal")
  let .unknown (.model "stale callable display") _ :=
      LiveClosureSource.run (invoke cert.view) [] 120 cert.candidate | throw (IO.userError "stale display accepted")
  let ⟨state, _, _⟩ ← IO.ofExcept (SourceEvidenceReplay.agree a b)
  let before ← origin cert state p.initial.installed
  let after ← origin cert state cert.candidate
  unless before == after do throw (IO.userError "export changed")
  return .ok after

public def main (args : List String) : IO Unit := do
  let [dir, control] := args | throw (IO.userError "expected directory and control")
  let root := System.FilePath.mk dir
  let source ← IO.FS.readFile (root / entry)
  let p ← IO.ofExcept (CallableReceiver.prepare [(entry, source)] entry
    [.move ⟨entry, target, [1], .exact []⟩, .rename ⟨entry, "marker", "shown"⟩])
  let parts ← p.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      p.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let verdict ← certifyOutput parts (root / "split") (root / "work") fun tree => do
    let cert ← IO.ofExcept (SourceReplayWorld.check p tree)
    let some file := tree.files.get? target | throw (IO.userError "missing moved file")
    for text in [none, file.sourceText.map (·.replace "live" "lost")] do
      let stale := {tree with files := tree.files.insert target {file with sourceText := text}}
      if (SourceReplayWorld.check p stale).isOk then throw (IO.userError "invalid readback accepted")
    match ← inspect cert control with
    | .ok result =>
      IO.FS.writeFile (root / "result") result
      return .ok ()
    | .error why => return .error why
  if ["normal", "swap", "alias", "inline"].contains control then IO.ofExcept verdict
  else
    let .error reason := verdict | throw (IO.userError "unexpected promotion")
    IO.FS.writeFile (root / "result") reason

module

import Operations.SourceEvidenceReplay
import Operations.SourceExchangeFrame
import Operations.SourceReplayWorld
import Operations.SourceScalarExchange
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS

private def entry := "entry.mjs"
private def target := "parts/factory.mjs"
private def left := "function () { /* 🌱 L */ return 7; }"
private def right := "function () { /* 🌱 R */ return 7; }"

private def helpers :=
  "function show(fn){return fn.toString();}" ++
  "function read(fn, again){return (again ? read : show)(again ? fn[0] : fn, false);}"

private def source (first : String) :=
  "function marker() {} function make(){return [" ++ first ++ "," ++ right ++ "];}" ++
  "const pair = make(); let current = pair[0]; const alias = current; current = pair[1];" ++
  helpers ++
  "export const a = read(pair, true); export const b = current + '!';" ++
  "if (a !== '" ++ left ++ "' || b !== '" ++ right ++ "!') throw 'wrong receiver';" ++
  "export const label = marker.name; export const answer = alias() + current();"

private def plan (first : String) (edit := false) (wrong := false) : Except String CallableReceiver.Plan :=
  let ops : List Operation := [.move ⟨entry, target, [1], .exact []⟩, .rename ⟨entry, "marker", "shown"⟩]
  let tail := if edit then "const text = read([make], true);"
              else if wrong then "const text = read([{toString: alias.toString}], true);"
              else ""
  let ops := if edit then ops ++ [.rename ⟨target, "make", "build"⟩] else ops
  CallableReceiver.prepare [(entry, source first ++ tail)] entry ops

private def capture (readEdited : Bool) : Except String CallableReceiver.Plan :=
  let first := "function () { return seed; }"
  let source := "const seed = 7; function make(){return [" ++ first ++ "," ++ right ++ "];}" ++
    helpers ++ "const pair = make(); const captured = pair[0]; export { captured as read };" ++
    "export const sibling = read([pair[1]], true);" ++
    "if (sibling !== '" ++ right ++ "') throw 'wrong sibling';" ++
    (if readEdited then "const text = read(pair, true);" else "")
  CallableReceiver.prepare [(entry, source)] entry
    [.move ⟨entry, target, [0, 1], .exact []⟩, .rename ⟨target, "seed", "initial"⟩]

-- Moving base and y executes base, y, x before any source request.
private def scalars :=
  "const base = 5; const x = 2; const y = 3;" ++
  "function make(){return [" ++ left ++ "];}" ++ helpers ++
  "const pair = make(); export const text = read(pair, true);" ++
  "if (text !== '" ++ left ++ "') throw 'wrong source'; export const answer = base + x * y;"

private def constants (ids : List Nat) : Except String CallableReceiver.Plan :=
  CallableReceiver.prepare [(entry, scalars)] entry [.move ⟨entry, target, ids, .exact []⟩]

-- The recursive read now runs in the split module before either scalar.
private def readFirst (nested : String) :=
  "function make(){return [" ++ nested ++ "];}" ++ helpers ++
  "const pair = make(); export const text = read(pair, true);" ++
  "const x = 2; const y = 3;" ++
  "if (text !== '" ++ left ++ "') throw 'wrong source'; export const answer = x * 10 + y;"

private def moveAfterRead (nested : String) : Except String CallableReceiver.Plan :=
  CallableReceiver.prepare [(entry, readFirst nested)] entry
    [.move ⟨entry, target, [0, 1, 2, 3, 4, 6], .exact []⟩]

/-- Give the host a real closure from outside the protected region. Only
the extra edge from that closure to the text cell should cause refusal. -/
private def checkCapture (s : State World.probe) (env : Env) (cell : Addr)
    (check : State World.probe → Except String Unit) : IO Unit := do
  let some binding := env.vars.lookup "show" | throw (IO.userError "missing show binding")
  let .ok (.obj addr) _ := readCell binding s | throw (IO.userError "missing show function")
  let some obj := s.objAt addr | throw (IO.userError "missing show object")
  let some (.closure fn closed fields) := obj.code | throw (IO.userError "expected show closure")
  let handed := { s with world := { s.world with handed := s.world.handed.push addr } }
  IO.ofExcept (check handed)
  let alias := { closed with vars := ("text", cell) :: closed.vars }
  let changed := { obj with code := some (.closure fn alias fields) }
  let forged := { handed with heap := handed.heap.modify addr.region (·.set! addr.index changed) }
  let .error "protected region reachable from the entry heap" := check forged |
    throw (IO.userError "accepted a handed closure capturing text")

private def checkReadFirst {p : CallableReceiver.Plan} {tree : Readback}
    (view : LiveClosureSource.View p tree) (program : Program) (first second : String) : IO Addr := do
  let .ok linked ready := link program (initialState World.probe program.regions p.final.startupDisplay)
    | throw (IO.userError "could not link the read-first program")
  let some (m, env) := linked.find? (fun (m, _) => m.name == program.entry)
    | throw (IO.userError "missing entry")
  let some name := m.exports.lookup "text" | throw (IO.userError "missing text export")
  let some cell := env.vars.lookup name | throw (IO.userError "missing text export cell")
  let schedule := unitsOf linked
  let some i := schedule.findIdx? (fun u => u.stmt matches .decl .const "text" _)
    | throw (IO.userError "missing text initializer")
  let decl :: a :: b :: useText :: rest := schedule.drop i
    | throw (IO.userError "missing numeric exchange after the recursive read")
  let .decl .const x (.num _) := a.stmt | throw (IO.userError "missing first scalar")
  let .decl .const y (.num _) := b.stmt | throw (IO.userError "missing second scalar")
  unless x == first && y == second && decl.env.vars.lookup "text" == some cell do
    throw (IO.userError "wrong scalar order or detached text export")
  let execute := LiveClosureSource.units (SourceEvidenceReplay.invoke view) 200
  let .ok () before := execute (schedule.take (i + 1)) ready
    | throw (IO.userError "recursive prefix failed")
  let .isTrue stored := (inferInstance :
      Decidable ((before.cellAt cell).bind Binding.value = some (.str left)))
    | throw (IO.userError "missing exact recursive source at the exchange")
  let check := SourceExchangeFrame.check view 200
  let ⟨frame⟩ ← IO.ofExcept (check [a, b] before cell.region)
  checkCapture before decl.env cell fun s => (check [a, b] s cell.region).map fun _ => ()
  match ran : execute [a, b] before with
  | .ok () after =>
    have _protected := SourceExchangeFrame.keeps_source frame stored ran
    let .ok (.str text) _ := readCell cell after | throw (IO.userError "lost text")
    unless text == left do throw (IO.userError "changed text")
    let .error "protected region in a statement capture" := check [useText] after cell.region |
      throw (IO.userError "missed the suffix read of text")
    let .ok () _ := execute (useText :: rest) after | throw (IO.userError "read-first suffix failed")
    return cell
  | _ => throw (IO.userError "scalar pair stopped")

private inductive Case where
  | normal | tamper | omitted | edited | wrong | fuel | stale | staleGraph | exchange | staleExchange | editedPrefix | readExchange
  deriving BEq

private def stage (root : System.FilePath) (name : String) (author p : CallableReceiver.Plan)
    (kind : Case) : IO Unit := do
  let parts ← author.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := root / name
  let verdict ← certifyOutput parts out (root / "work") fun tree => do
    if kind == .editedPrefix then
      -- Same lowered graph and same exchange, but the nested comment changed.
      discard <| IO.ofExcept (GraphRealization.check p.input p.initial p.final tree)
      let result := SourceScalarExchange.check p tree
      let .error "missing or changed physical callable source" := result |
        throw (IO.userError "expected refusal of edited prefix source")
      return result.map fun _ => ()
    if kind == .staleExchange then
      -- Same input and destination, but the staged split moved base and x.
      discard <| IO.ofExcept (SourceReplayWorld.check author tree)
      let .error "expected a changed schedule" := SourceScalarExchange.check author tree |
        throw (IO.userError "ordered move counted as an exchange")
      if (GraphRealization.check p.input p.initial p.final tree).isOk then
        throw (IO.userError "stale scalar placement passed physical realization")
      return (SourceScalarExchange.check p tree).map fun _ => ()
    let exchange := kind == .exchange || kind == .readExchange
    let universal := if exchange then SourceScalarExchange.check p tree
                     else SourceReplayWorld.check p tree
    if kind == .staleGraph then
      -- A valid older graph lacks the newly requested source read.
      discard <| IO.ofExcept (SourceReplayWorld.check author tree)
      if (GraphRealization.check p.input p.initial p.final tree).isOk then
        throw (IO.userError "stale graph passed physical realization")
      return universal.map fun _ => ()
    let checked := SourceEvidenceReplay.check p tree (if kind == .fuel then 0 else 200)
    let accept := checked.map fun _ => ()
    if kind == .tamper then
      -- The changed comment is invisible to lowered program identity.
      discard <| IO.ofExcept (GraphRealization.check p.input p.initial p.final tree)
      let .error "missing or changed physical callable source" := accept |
        throw (IO.userError "expected physical slice mismatch")
      return accept
    -- Obtain the universal witness before requiring a normal probe outcome.
    let certificate ← IO.ofExcept universal
    let joined := certificate.joined
    let some moved := certificate.candidate.find target | throw (IO.userError "missing split")
    if moved.body.isEmpty then throw (IO.userError "empty split")
    if kind == .omitted then
      let fewer := joined.view.rows.drop 1
      discard <| IO.ofExcept (CallablePromotion.check p tree fewer)
      return (CallablePromotion.checkView SourceEvidence.projection p tree fewer).map fun _ => ()
    if kind == .edited || kind == .wrong then
      let (.unknown (.model "unverified ordinary callable source") _,
           .unknown (.model "unverified ordinary callable source") _) ←
          IO.ofExcept (LiveClosureSource.replay joined.view 200 SourceEvidenceReplay.invoke) |
        throw (IO.userError "unsupported receiver did not stop both runs")
      return accept
    if kind == .fuel then
      let (.fuel, .fuel) ← IO.ofExcept (LiveClosureSource.replay joined.view 0 SourceEvidenceReplay.invoke) |
        throw (IO.userError "expected exhaustion")
      return accept
    let (.unknown .., .unknown ..) ← IO.ofExcept (LiveClosureSource.replay joined.view 200) |
      throw (IO.userError "outer-only dispatch unexpectedly answered a returned call")
    let witness ← IO.ofExcept checked
    if kind == .readExchange then
      let original ← checkReadFirst joined.view p.initial.installed "x" "y"
      let staged ← checkReadFirst joined.view certificate.candidate "y" "x"
      unless original == staged do throw (IO.userError "text changed address across split")
    if exchange then
      if (SourceReplayWorld.check p tree).isOk then
        throw (IO.userError "ordered certificate accepted exchanged units")
      return accept
    if kind == .stale then
      -- Inject a stale display only into the negative control. Both runs
      -- finish; the actual comparison in the gate must refuse the mismatch.
      let decoded ← IO.ofExcept (GraphRealization.decode p.input p.final tree)
      let installed ← IO.ofExcept (LinkedInput.installTemplates decoded p.final.templates)
      let .ok () stale := LiveClosureSource.run (SourceEvidenceReplay.invoke joined.view) [] 200 installed |
        throw (IO.userError "stale control stopped")
      return (SourceEvidenceReplay.agree (.ok () witness.state) (.ok () stale)).map fun _ => ()
    unless witness.state.display == p.final.startupDisplay && !p.final.startupDisplay.isEmpty do
      throw (IO.userError "expected a nonempty final display")
    return accept
  let expected := kind == .normal || kind == .exchange || kind == .readExchange
  unless verdict.isOk == expected && (← out.pathExists) == expected do
    throw (IO.userError s!"{name}: unexpected promotion {repr verdict}")

public def main (args : List String) : IO Unit := do
  let [dir] := args | throw (IO.userError "expected test output directory")
  let root := System.FilePath.mk dir
  let original ← IO.ofExcept (plan left)
  IO.FS.writeFile (root / entry) (source left)
  let .unknown .. := runProgram World.probe original.final.startupDisplay 200 original.initial.installed |
    throw (IO.userError "stock evaluator did not stop")
  stage root "split" original original .normal
  stage root "omitted" original original .omitted
  stage root "fuel" original original .fuel
  stage root "stale" original original .stale
  let altered ← IO.ofExcept (plan (left.replace "🌱 L" "🌱 X"))
  stage root "tamper" altered original .tamper
  let edited ← IO.ofExcept (plan left true)
  stage root "edited" edited edited .edited
  let wrong ← IO.ofExcept (plan left (wrong := true))
  stage root "wrong" wrong wrong .wrong
  let captured ← IO.ofExcept (capture false)
  stage root "capture" captured captured .normal
  let requested ← IO.ofExcept (capture true)
  stage root "capture-edited" requested requested .edited
  stage root "stale-graph" captured requested .staleGraph
  IO.FS.writeFile (root / "scalars.mjs") scalars
  let exchanged ← IO.ofExcept (constants [0, 2])
  stage root "exchange" exchanged exchanged .exchange
  let ordered ← IO.ofExcept (constants [0, 1])
  stage root "stale-exchange" ordered exchanged .staleExchange
  IO.FS.writeFile (root / "read-first.mjs") (readFirst left)
  let readFirstPlan ← IO.ofExcept (moveAfterRead left)
  stage root "read-first" readFirstPlan readFirstPlan .readExchange
  let editedPrefix ← IO.ofExcept (moveAfterRead (left.replace "🌱 L" "🌱 X"))
  stage root "edited-prefix" editedPrefix readFirstPlan .editedPrefix

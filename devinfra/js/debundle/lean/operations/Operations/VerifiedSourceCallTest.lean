module

import EsmSplit.CoreJS.StateMatch
import Operations.SourceReplayWorld
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS

private def entry := "entry.mjs"
private def target := "parts/value.mjs"
private def raw := "function value() { /* 🌱 */ return 7; }"

-- The closed probe cannot read even the Function binding. Supply only
-- those two identities, never a call result or callable source.
private def realm : World :=
  { World.probe with hostRef := fun
      | .binding "Function", s => some (.identity IntrinsicName.function, s)
      | .property IntrinsicName.function "prototype", s => some (.identity Function.prototypeHandle, s)
      | _, _ => none }

private inductive Case where
  | direct | guarded | varCall | varMissing | varThrow | fallback | wrong | edited | absent | noView | stale
  | nested | nestedThrow | nestedMissing
  | sequence | sequenceThrow | sequenceMissing
  | binary | binaryThrow | binaryMissing
  deriving BEq

private def statementsCase (shouldThrow : Bool) :=
  let expected := if shouldThrow then "first" else raw
  raw ++ "function marker(){} const inspect = Function.prototype.toString;" ++
  "export let phase = 'start'; let selected = marker;" ++
  "function read(){phase = 'first';" ++
  (if shouldThrow then "throw phase;" else "") ++
  "selected = value; phase = 'selected'; return inspect.call(selected); phase = 'late';}" ++
  "function guarded(){try {return read();} catch (err) {return err;}}" ++
  "export var text = guarded(); export const label = marker.name;" ++
  "if (text !== '" ++ expected ++ "' || phase !== '" ++
  (if shouldThrow then "first" else "selected") ++ "') throw 'wrong sequence';"

-- The callee is captured before first() replaces it. The later operand
-- must instead observe the new selection, including across the split.
private def binaryCase (shouldThrow : Bool) :=
  let expected := if shouldThrow then "first" else raw ++ "!"
  let phase := if shouldThrow then "first" else "called"
  raw ++ "function marker(){} export let phase = 'start'; let selected = marker;" ++
  "function pick(a,b){phase = 'called'; return b;} let dispatch = pick;" ++
  "function first(){phase = 'first'; selected = value; dispatch = marker;" ++
  (if shouldThrow then "throw phase;" else "") ++
  "} function read(){try {return dispatch(first(), selected + '!');} catch (err) {return err;}}" ++
  "export var text = read(); export const label = marker.name;" ++
  "if (text !== '" ++ expected ++ "' || phase !== '" ++ phase ++ "') throw 'wrong binary order';"

private def argumentsCase (shouldThrow : Bool) :=
  let middle := if shouldThrow then "fail()" else "inspectValue(value)"
  let expected := if shouldThrow then "first" else raw
  let phase := if shouldThrow then "first" else "called"
  raw ++ "function marker(){} const inspect = Function.prototype.toString;" ++
  "export let phase = 'start'; function first(){phase = 'first';}" ++
  "function inspectValue(fn){try {return inspect.call(fn);} catch (err) {return 'wrong';}}" ++
  "function fail(){throw phase;} function later(){phase = 'later';}" ++
  "function pick(a,b,c){if (phase !== 'later') throw 'order'; phase = 'called'; return b;}" ++
  "function read(){try {return pick(first()," ++ middle ++ ",later());} catch (err) {return err;}}" ++
  "export var text = read(); export const label = marker.name;" ++
  "if (text !== '" ++ expected ++ "' || phase !== '" ++ phase ++ "') throw 'wrong result';"

private def specimen (kind : Case) (fn := raw) :=
  let expected := if kind == .fallback then "fallback" else if kind == .wrong then "[object Object]" else raw
  let body := match kind with
    | .direct => "return inspect.call(value);"
    | .fallback => "try { return fail(); } catch (err) { if (err !== 'caught') throw err; } return 'fallback';"
    | _ => "try { return inspect.call(value); } catch (err) {} return value + '';"
  -- The hoisted var already holds a value when the initializer runs.
  let init := match kind with
    | .varCall | .varMissing | .varThrow =>
      "text = 'before'; export const prior = text; " ++
      (if kind == .varThrow then "function stop(){throw text;} export var text = stop();"
       else "export var text = toSource(value);")
    | _ => "export const text = toSource(" ++ (if kind == .wrong then "{}" else "value") ++ ");"
  fn ++ "function marker(){} const inspect = Function.prototype.toString;" ++
  (if kind == .fallback then "function fail(){throw 'caught';}" else "") ++
  "function toSource(value) {" ++ body ++
  "}" ++ init ++
  "if (text !== '" ++ expected ++ "') throw 'wrong text'; export const label = marker.name;"

private def plan (src : String) :=
  CallableReceiver.prepare [(entry, src)] entry
    [.move ⟨entry, target, [0], .exact []⟩, .rename ⟨entry, "marker", "shown"⟩]

private def compareRuns (a b : Res realm Unit) : Except String Unit := do
  let .ok () sa := a | throw "original stopped"
  let .ok () sb := b | throw "candidate stopped"
  let _ : DecidableEq realm.σ := inferInstanceAs (DecidableEq Unit)
  if (StateMatch.state sa sb).isSome then return () else throw "different startup states"

private def checkStored (program : Program) (stopped : State realm) (key expected : String) : IO Unit := do
  let .ok linked _ := link program (initialState realm program.regions stopped.display) |
    throw (IO.userError "failed to recover linked export")
  let some (m, env) := linked.find? fun (m, _) => m.name == program.entry |
    throw (IO.userError "missing entry")
  let some cell := (m.exports.lookup key).bind (fun x => env.vars.lookup x) |
    throw (IO.userError "missing export cell")
  let .ok (.str value) _ := readCell cell stopped | throw (IO.userError "missing export value")
  unless value == expected do throw (IO.userError s!"unexpected {key} after abrupt initializer")

private def stage (root : System.FilePath) (name : String) (kind : Case) : IO Unit := do
  let src := match kind with
    | .binary | .binaryMissing => binaryCase false
    | .binaryThrow => binaryCase true
    | .nested | .nestedMissing => argumentsCase false
    | .nestedThrow => argumentsCase true
    | .sequence | .sequenceMissing => statementsCase false
    | .sequenceThrow => statementsCase true
    | _ => specimen kind
  IO.FS.writeFile (root / (name ++ ".mjs")) src
  let p ← IO.ofExcept (plan src)
  let author ← if kind == .edited then IO.ofExcept (plan (specimen kind (raw.replace "🌱" "🌵")))
               else pure p
  let parts ← author.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := root / name
  let verdict ← certifyOutput parts out (root / "work") fun tree => do
    let checked := SourceReplayWorld.check p tree
    if kind == .edited then
      discard <| IO.ofExcept (GraphRealization.check p.input p.initial p.final tree)
      let .error "missing or changed physical callable source" := checked |
        throw (IO.userError "expected physical slice mismatch")
      return checked.map fun _ => ()
    let cert ← IO.ofExcept checked
    let view := cert.joined.view
    let display := p.final.startupDisplay
    let some moved := cert.candidate.find target | throw (IO.userError "missing split")
    if moved.body.isEmpty || display.isEmpty then throw (IO.userError "missing move or rename")
    -- The throw must succeed even without a single source row: a premature
    -- conversion would be an uncatchable model stop.
    let missing := kind == .absent || kind == .varMissing || kind == .nestedMissing ||
      kind == .sequenceMissing || kind == .binaryMissing || kind == .binaryThrow
    let source ← if missing then do
        let some empty := LiveClosureSource.view? p tree [] | throw (IO.userError "missing empty view")
        pure (some empty)
      else pure (if kind == .noView then none else some view)
    let start := LiveClosureSource.run (RecursiveSource.call (W := realm) source)
    let a := start display 200 p.initial.installed
    let b := start (if kind == .stale then [] else display) 200 cert.candidate
    let result := compareRuns a b
    match kind with
    | .noView =>
      -- No view leaves the host call stock; catch cannot recover a model stop.
      let (.unknown (.world x) _, .unknown (.world y) _) := (a, b) |
        throw (IO.userError "expected stock call stop")
      unless x == "host function Function.prototype.call is called" && x == y do
        throw (IO.userError s!"unexpected host call: {x}, {y}")
    | .varThrow =>
      let (.throw (.str "before") sa, .throw (.str "before") sb) := (a, b) |
        throw (IO.userError "expected RHS to throw the old binding")
      checkStored p.initial.installed sa "text" "before"
      checkStored cert.candidate sb "text" "before"
    | .absent | .wrong | .varMissing | .nestedMissing | .sequenceMissing | .binaryMissing =>
      let (.unknown (.model "unverified ordinary callable source") sa,
           .unknown (.model "unverified ordinary callable source") sb) := (a, b) |
        throw (IO.userError "expected unverified receiver stop")
      if kind == .sequenceMissing then
        checkStored p.initial.installed sa "phase" "selected"
        checkStored cert.candidate sb "phase" "selected"
      if kind == .nestedMissing || kind == .binaryMissing then
        checkStored p.initial.installed sa "phase" "first"
        checkStored cert.candidate sb "phase" "first"
      if kind == .varMissing then
        checkStored p.initial.installed sa "text" "before"
        checkStored cert.candidate sb "text" "before"
    | .stale =>
      let .error "different startup states" := result | throw (IO.userError "expected display mismatch")
    | _ => pure ()
    return result
  let accepted := kind == .binary || kind == .binaryThrow ||
    kind == .sequence || kind == .sequenceThrow || kind == .nested || kind == .nestedThrow ||
    kind == .varCall || kind == .direct || kind == .guarded || kind == .fallback
  unless verdict.isOk == accepted && (← out.pathExists) == accepted do
    throw (IO.userError s!"{name}: unexpected promotion {repr verdict}")

public def main (args : List String) : IO Unit := do
  let [dir] := args | throw (IO.userError "expected test output directory")
  let root := System.FilePath.mk dir
  for (name, kind) in [("direct", Case.direct), ("guarded", .guarded), ("fallback", .fallback),
                       ("var-call", .varCall), ("var-missing", .varMissing), ("var-throw", .varThrow),
                       ("nested", .nested), ("nested-throw", .nestedThrow), ("nested-missing", .nestedMissing),
                       ("binary", .binary), ("binary-throw", .binaryThrow), ("binary-missing", .binaryMissing),
                       ("sequence", .sequence), ("sequence-throw", .sequenceThrow),
                       ("sequence-missing", .sequenceMissing), ("wrong", .wrong),
                       ("edited", .edited), ("absent", .absent), ("no-view", .noView), ("stale", .stale)] do
    stage root name kind

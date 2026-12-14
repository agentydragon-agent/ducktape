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
  | direct | guarded | fallback | wrong | edited | absent | noView | stale
  deriving BEq

private def specimen (kind : Case) (fn := raw) :=
  let expected := if kind == .fallback then "fallback" else if kind == .wrong then "[object Object]" else raw
  let body := match kind with
    | .direct => "return inspect.call(value);"
    | .fallback => "try { return fail(); } catch (err) { if (err !== 'caught') throw err; } return 'fallback';"
    | _ => "try { return inspect.call(value); } catch (err) {} return value + '';"
  fn ++ "function marker(){} const inspect = Function.prototype.toString;" ++
  (if kind == .fallback then "function fail(){throw 'caught';}" else "") ++
  "function toSource(value) {" ++ body ++
  "} export const text = toSource(" ++ (if kind == .wrong then "{}" else "value") ++ ");" ++
  "if (text !== '" ++ expected ++ "') throw 'wrong text'; export const label = marker.name;"

private def plan (src : String) :=
  CallableReceiver.prepare [(entry, src)] entry
    [.move ⟨entry, target, [0], .exact []⟩, .rename ⟨entry, "marker", "shown"⟩]

private def compareRuns (a b : Res realm Unit) : Except String Unit := do
  let .ok () sa := a | throw "original stopped"
  let .ok () sb := b | throw "candidate stopped"
  let _ : DecidableEq realm.σ := inferInstanceAs (DecidableEq Unit)
  if (StateMatch.state sa sb).isSome then return () else throw "different startup states"

private def stage (root : System.FilePath) (name : String) (kind : Case) : IO Unit := do
  let src := specimen kind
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
    let source ← if kind == .absent then do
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
    | .absent | .wrong =>
      let (.unknown (.model "unverified ordinary callable source") _,
           .unknown (.model "unverified ordinary callable source") _) := (a, b) |
        throw (IO.userError "expected unverified receiver stop")
    | .stale =>
      let .error "different startup states" := result | throw (IO.userError "expected display mismatch")
    | _ => pure ()
    return result
  let accepted := kind == .direct || kind == .guarded || kind == .fallback
  unless verdict.isOk == accepted && (← out.pathExists) == accepted do
    throw (IO.userError s!"{name}: unexpected promotion {repr verdict}")

public def main (args : List String) : IO Unit := do
  let [dir] := args | throw (IO.userError "expected test output directory")
  let root := System.FilePath.mk dir
  for (name, kind) in [("direct", Case.direct), ("guarded", .guarded), ("fallback", .fallback),
                       ("wrong", .wrong),
                       ("edited", .edited), ("absent", .absent), ("no-view", .noView), ("stale", .stale)] do
    stage root name kind

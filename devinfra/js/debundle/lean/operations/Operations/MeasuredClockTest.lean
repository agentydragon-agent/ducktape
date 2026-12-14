module

import Operations.MeasuredClock
import Operations.SourceReplayWorld
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations CoreJS ModuleFiles

private def observations : NodeObservations :=
  { globals := [], weakMapTag := false, tags := [], inheritedCall := false,
    weakMapToString := false, extraSources := [] }

private def stored {w : World} (program : Program) (s : State w) (file key : String)
    (expected : Nat) : Except String Unit := do
  let .ok linked _ := link program (initialState w program.regions s.display) | throw "link failed"
  let some (m, env) := linked.find? fun (m, _) => m.name == file | throw "missing module"
  let some cell := (m.exports.lookup key).bind (fun x => env.vars.lookup x) | throw "missing export"
  let .ok (.num value) _ := readCell cell s | throw "missing timestamp"
  unless value == Float.ofNat expected do throw "wrong timestamp"

private def replay (ps : List HostPromise) (p : CallableReceiver.Plan) (tree : Readback)
    (times : Array Nat) (early : Bool) : Except String Unit := do
  let cert ← SourceReplayWorld.check p tree
  let #[first, second, control] := times | throw "expected two timestamps and a control"
  let exact := if early then #[control] else #[first, second]
  let surplus := if early then #[control, second] else times
  let display := p.final.startupDisplay
  for program in [p.initial.installed, cert.candidate] do
    let stock := (HostPromise.premisesFor ps).specialize (nodeVmWorld ps observations)
    let .unknown (.world "Date.now exhausted the deployment input") _ :=
        runProgram stock display 200 program | throw "stock clock unexpectedly available"
    for rows in (if early then [#[], exact, surplus] else [#[], #[first], exact, surplus]) do
      let t ← MeasuredClock.parse (Lean.toJson rows)
      discard <| MeasuredClock.admit ps observations t
      let w := MeasuredClock.world ps observations t
      let result := LiveClosureSource.run
        (RecursiveSource.call (W := w) (some cert.joined.view)) display 200 program
      if rows.size < exact.size then
        let .unknown (.world "Date.now exhausted the deployment input") s := result |
          throw "expected exhaustion"
        unless s.world.state.2.nowConsumed == rows.size do throw "wrong exhausted cursor"
        if !rows.isEmpty then stored program s "start.mjs" "first" first
      else
        let s ← match result, early with
          | .ok () s, false => do
            stored program s "entry.mjs" "second" second
            pure s
          | .throw (.str "early") s, true => pure s
          | .unknown why _, _ => throw why.message
          | _, _ => throw "unexpected completion"
        stored program s "start.mjs" "first" (if early then control else first)
        let cursor := s.world.state.2
        unless cursor.nowConsumed == exact.size do throw "wrong consumption"
        if rows.size == exact.size then t.replay.checkConsumed cursor
        else
          let .error "unused Date.now deployment inputs" := t.replay.checkConsumed cursor |
            throw "expected surplus rejection"

public def main (args : List String) : IO Unit := do
  let [dir, tape] := args | throw (IO.userError "expected directory and trace")
  let root := System.FilePath.mk dir
  let t ← IO.ofExcept (MeasuredClock.parse (← IO.ofExcept (Lean.Json.parse tape)))
  let ids := ["typeof-undefined:global", "typeof-undefined:self", "ecmascript", "ecmascript-global",
    "global-property-undefined:__core-js_shared__", "typeof-undefined:exports"]
  let host ← IO.ofExcept (ids.foldlM (fun (a : HostPromises) id => do
    a.add (← HostPromise.ofId id)) {})
  for name in ["normal", "early"] do
    let p ← IO.ofExcept (CallableReceiver.prepare
      [("start.mjs", ← IO.FS.readFile (root / "start.mjs")),
       ("entry.mjs", ← IO.FS.readFile (root / (name ++ ".mjs")))]
      "entry.mjs" [.move ⟨"entry.mjs", "read.mjs", [1], .exact []⟩])
    let parts ← p.final.checked.parts.mapM fun part => do
      let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
        p.final.nodes part.file.source (some part.file.name) part.renames.display)
      pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
              renames := part.renames } : OutputPart)
    let verdict ← certifyOutput parts (root / name) (root / "work") fun tree =>
      pure (replay host.given p tree t.replay.now (name == "early"))
    IO.ofExcept verdict

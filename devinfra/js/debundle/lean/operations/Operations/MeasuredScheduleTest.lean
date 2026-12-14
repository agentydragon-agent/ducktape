module

import Operations.MeasuredSchedule
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations CoreJS ModuleFiles

private def entry := "entry.mjs"
private def target := "part.mjs"
private def raw := "function sample(){ /* text */ return 7; }"
private def src := raw ++ "function marker(){} export const label = marker.name;" ++
  "export const text = sample + ''; export const stamp = Date.now();" ++
  "Promise.resolve(1).then(sample);"

private def plan (source : String) :=
  CallableReceiver.prepare [(entry, source)] entry
    [.move ⟨entry, target, [0], .exact []⟩, .rename ⟨entry, "marker", "shown"⟩]

private def obs : NodeObservations :=
  { globals := [], weakMapTag := false, tags := [], inheritedCall := false,
    weakMapToString := false, extraSources := [] }

private def stage (root : System.FilePath) (name : String) (author : CallableReceiver.Plan)
    (check : Readback → IO (Except String Unit)) (expected : Option String) : IO Unit := do
  let parts ← author.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := root / name
  let result ← certifyOutput parts out (root / "work") check
  let reason := match result with
    | .ok () => none
    | .error why => some why
  unless reason == expected && (← out.pathExists) == expected.isNone do
    throw (IO.userError s!"{name}: unexpected result {repr result}")

public def main (args : List String) : IO Unit := do
  let [dir, data] := args | throw (IO.userError "expected directory and clock data")
  let root := System.FilePath.mk dir
  let times ← IO.ofExcept (parseStartupTimes (← IO.ofExcept (Lean.Json.parse data)))
  let #[first, _] := times | throw (IO.userError "expected two inputs")
  let tape ← IO.ofExcept (MeasuredClock.parse (Lean.toJson #[first]))
  let empty ← IO.ofExcept (MeasuredClock.parse (.arr #[]))
  let extra ← IO.ofExcept (MeasuredClock.parse (Lean.toJson times))
  let ps := [HostPromise.ecmascript, HostPromise.ecmascriptGlobal]
  let p ← IO.ofExcept (plan src)
  IO.FS.writeFile (root / "original.mjs") src
  let run := fun (q : CallableReceiver.Plan) tree display input fuel =>
    MeasuredSchedule.check q tree display ps obs input fuel
  let test := fun (q : CallableReceiver.Plan) tree =>
    pure ((run q tree q.final.startupDisplay tape 200).map fun _ => ())
  stage root "normal" p (fun tree => do
    let c ← IO.ofExcept (run p tree p.final.startupDisplay tape 200)
    have _ := c.both
    unless c.jobs == ⟨0, 1, 0, 0, false⟩ && c.state.world.state.1.2.nowConsumed == 1 do
      throw (IO.userError s!"unexpected residual {repr c.jobs}")
    return .ok ()) none
  -- Same two-read program and checked view. Both tapes complete on their
  -- own. Cross only the service and expected order, keeping the count fixed.
  let pair ← IO.ofExcept (plan (src ++ "export const later = Date.now();"))
  let forward ← IO.ofExcept (MeasuredClock.parse (Lean.toJson #[17, 35]))
  let backward ← IO.ofExcept (MeasuredClock.parse (Lean.toJson #[35, 17]))
  stage root "reversed" pair (fun tree => pure do
    let checked ← run pair tree pair.final.startupDisplay forward 200
    discard <| run pair tree pair.final.startupDisplay backward 200
    let vm := ClockContract.monitor (MeasuredClock.base ps obs backward) (ClockContract.bits forward)
    let w := (HostPromise.premisesFor ps).specialize vm
    let view := CallableCache.view pair tree checked.rows checked.joined
    let start := LiveClosureSource.run (W := w) (RecursiveSource.call (some view))
      pair.final.startupDisplay 200
    let .unknown (.world why) state := start pair.initial.installed |
      throw "accepted reversed replies"
    unless state.world.state.1.2.nowConsumed == 1 && state.world.state.2.seen.isEmpty do
      throw "failed to reject the first reversed reply"
    have _both := SourceReplayWorld.ordered (RecursiveSource.call (W := w) (some view))
      checked.ordered pair.final.startupDisplay 200
    throw why) (some "unexpected Date.now reply")
  stage root "display" p (fun tree => pure ((run p tree [] tape 200).map fun _ => ()))
    (some "wrong startup display")
  stage root "missing" p (fun tree => pure ((run p tree p.final.startupDisplay empty 200).map fun _ => ()))
    (some "Date.now exhausted the deployment input")
  stage root "extra" p (fun tree => pure ((run p tree p.final.startupDisplay extra 200).map fun _ => ()))
    (some "unused Date.now deployment inputs")
  stage root "fuel" p (fun tree => pure ((run p tree p.final.startupDisplay tape 0).map fun _ => ()))
    (some "startup did not finish normally")
  let edited ← IO.ofExcept (plan (src.replace "/* text */" "/*      */"))
  stage root "text" edited (test p) (some "physical callable mismatch")
  -- The graph still realizes the move, but renaming inside the slice
  -- removes its neutral source row. Both conversions would stop.
  let omitted ← IO.ofExcept (CallableReceiver.prepare [(entry, src)] entry
    [.move ⟨entry, target, [0], .exact []⟩, .rename ⟨target, "sample", "changed"⟩])
  stage root "omitted" omitted (test omitted) (some "unverified ordinary callable source")
  let abrupt ← IO.ofExcept (plan (src ++ "throw stamp;"))
  stage root "throw" abrupt (test abrupt) (some "startup did not finish normally")
  let swapped ← IO.ofExcept (CallableReceiver.prepare
    [(entry, "const base = 5; const x = 2; const y = 3;" ++ src)] entry
    [.move ⟨entry, target, [0, 2], .exact []⟩])
  stage root "order" swapped (test swapped) (some "different active schedules")

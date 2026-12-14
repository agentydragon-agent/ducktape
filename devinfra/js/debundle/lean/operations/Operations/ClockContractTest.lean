module

import Operations.ClockContract
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations CoreJS ModuleFiles

private def observations : NodeObservations :=
  { globals := [], weakMapTag := false, tags := [], inheritedCall := false,
    weakMapToString := false, extraSources := [] }

private def stored {w : World} (program : Program) (s : State w) (key : String)
    (expected : Val) : Except String Unit := do
  let .ok linked _ := link program (initialState w program.regions s.display) | throw "link failed"
  let cells ← EntryExports.resolve program.entry linked
  let some cell := cells.lookup key | throw s!"missing {key}"
  let .ok value _ := readCell cell s | throw s!"uninitialized {key}"
  unless value == expected do throw s!"wrong {key}"

private inductive Expect where
  | complete | exhausted | surplus
  deriving DecidableEq

private def replay {p : CallableReceiver.Plan} {tree : Readback}
    (cert : SourceReplayWorld.Certified p tree) (ps : List HostPromise)
    (rows : Array Nat) (expected : Expect) : Except String Unit := do
  let t ← MeasuredClock.parse (Lean.toJson rows)
  let base := ClockContract.monitor (MeasuredClock.base ps observations t) (ClockContract.bits t)
  discard <| HostPromise.admitObservations ((HostPromise.premisesFor ps).satisfied_specialize base) ps
  let w := ClockContract.world ps observations t
  let start := LiveClosureSource.run (RecursiveSource.call (W := w) (some cert.joined.view))
    p.final.startupDisplay 200
  let original := start p.initial.installed
  if accepted : ClockContract.complete original = true then
    have _both := ClockContract.physical cert ps observations t 200 accepted
    unless expected == .complete do throw "accepted a short or surplus input"
  else if expected == .complete then
    throw "refused an exact input"
  for program in [p.initial.installed, cert.candidate] do
    let result := start program
    match expected, result with
    | .exhausted, .unknown (.world "Date.now exhausted the deployment input") s =>
      unless s.world.state.2.seen.reverse == ClockContract.bits t && !ClockContract.complete result do
        throw "exhaustion lost the delivered prefix or counted as completion"
    | want, .ok () s =>
      if want == .exhausted then throw "expected clock exhaustion"
      unless ClockContract.complete result == (want == .complete) do throw "wrong clock consumption"
      let some a := rows[0]? | throw "no first value"
      let some b := rows[1]? | throw "no second value"
      let extra := decide (a + 10 ≤ b)
      let last := if extra then rows[2]?.getD b else b
      stored program s "first" (.num (Float.ofNat a))
      stored program s "second" (.num (Float.ofNat b))
      stored program s "extra" (.bool extra)
      stored program s "last" (.num (Float.ofNat last))
    | _, .unknown why _ => throw why.message
    | _, _ => throw "unexpected termination"

/-- Both inputs take the same path with the same number of reads.
Only the order differs. Supply the real service one and the monitor the other. -/
private def wrongOrder {p : CallableReceiver.Plan} {tree : Readback}
    (cert : SourceReplayWorld.Certified p tree) (ps : List HostPromise) : Except String Unit := do
  let supplied ← MeasuredClock.parse (Lean.toJson [100, 109])
  let reversed ← MeasuredClock.parse (Lean.toJson [109, 100])
  let base := ClockContract.monitor (MeasuredClock.base ps observations supplied) (ClockContract.bits reversed)
  let w := (HostPromise.premisesFor ps).specialize base
  for program in [p.initial.installed, cert.candidate] do
    let .unknown (.world "unexpected Date.now reply") s :=
        LiveClosureSource.run (RecursiveSource.call (W := w) (some cert.joined.view))
          p.final.startupDisplay 200 program | throw "accepted reordered readings"
    unless s.world.state.1.2.nowConsumed == 1 && s.world.state.2.seen.isEmpty do
      throw "expected rejection on the first mismatched reply"

public def main (args : List String) : IO Unit := do
  let [dir, phase, json] := args | throw (IO.userError "expected root, phase and input")
  let root := System.FilePath.mk dir
  let native ← IO.ofExcept (MeasuredClock.parse (← IO.ofExcept (Lean.Json.parse json)))
  let ids := ["typeof-undefined:global", "typeof-undefined:self", "ecmascript", "ecmascript-global",
    "global-property-undefined:__core-js_shared__", "typeof-undefined:exports"]
  let host ← IO.ofExcept (ids.foldlM (fun (a : HostPromises) id => do
    a.add (← HostPromise.ofId id)) {})
  let p ← IO.ofExcept (CallableReceiver.prepare
    [("entry.mjs", ← IO.FS.readFile (root / "entry.mjs"))]
    "entry.mjs" [.move ⟨"entry.mjs", "sample.mjs", [0], .exact []⟩])
  let parts ← p.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      p.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := if phase == "source" then "out" else "rechecked"
  let verdict ← certifyOutput parts (root / out) (root / "work") fun tree => pure do
    let cert ← SourceReplayWorld.check p tree
    let check := replay cert host.given
    check native.replay.now .complete
    if phase == "source" then
      for rows in [#[0, 0], #[100, 109], #[109, 100], #[100, 110, 1], #[0, 8640000000000000, 0]] do
        check rows .complete
      check #[100, 110] .exhausted
      check #[110, 100, 1] .surplus
      wrongOrder cert host.given
  IO.ofExcept verdict

module

import Operations.GraphReadbackTrace
import Operations.GraphRealization
import Operations.StartupTransfer
import Operations.DeploymentStartup
import EsmSplit.CoreJS.Runtime.ECMAScript.Startup
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def observe {p : Program} {w : World} {d : Display} (link : CheckedLink p w d)
    (live : Addr) : IO Unit := do
  let cells ← IO.ofExcept (EntryExports.resolve p.entry link.linked)
  let some result := cells.lookup "result" | throw (IO.userError "missing result")
  let trace := machineTrace 256 0 (unitsOf link.linked) link.ready
  let .normal _ paused := trace | throw (IO.userError "startup stopped")
  let [.reaction _ none (some _) (.num 2)] := paused.jobs.toList
    | throw (IO.userError "expected a suspended await")
  let .ok .undef _ := readCell live paused | throw (IO.userError "live written before drain")
  let .ok (.obj promise) _ := readCell result paused | throw (IO.userError "missing promise")
  let out := trace.finish 256
  unless OrderedMachine.observed cells live result promise (.num 42) (.num 42) out do
    throw (IO.userError "wrong live cell, resumed write or settlement")
  let .ok () final := out | throw (IO.userError "job drain stopped")
  unless final.jobs.isEmpty do throw (IO.userError "residual jobs after drain")

private def observeSync {p : Program} {w : World} {d : Display} (link : CheckedLink p w d)
    (live : Addr) : IO Unit := do
  let .ok () final := Machine.runUnits 256 (unitsOf link.linked) link.ready
    | throw (IO.userError "synchronous control stopped")
  unless final.jobs.isEmpty do throw (IO.userError "unexpected synchronous job")
  let .ok (.num 42) _ := readCell live final | throw (IO.userError "wrong synchronous write")

/-- The same unproved scope must fail with and without suspension, even
when both runs finish with the expected live cell. -/
private def check (seed : String) (direct := true) (suspend := true) : IO Unit := do
  let body := if suspend then
      "export var live; async function start() { const delta = await Promise.resolve(2); " ++
      "live = seed + delta; return live; } export const result = start();"
    else "export var live = seed + 2;"
  let parsed ← IO.ofExcept (NativeJs.resolveSource ("const seed = " ++ seed ++ "; " ++ body))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let promises := [HostPromise.ecmascript]
  let world := HostPremises.ecmascript.specialize ECMAScriptStartup.world
  let ⟨admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
    (HostPremises.satisfied_specialize HostPremises.ecmascript ECMAScriptStartup.world) promises)
  let move := Operation.move ⟨entry.name, "seed.mjs", [0], .exact []⟩
  match initialized : GraphState.init promises entry.name input with
  | .error why => throw (IO.userError why)
  | .ok graph =>
    let step := leveled (fun s : GraphState => s.layout.strength) (·.apply · [])
    match run : applyKeepGoing step (graph, #[]) [move] with
    | (_, bad :: _) => throw (IO.userError bad.refusal.reason)
    | ((next, _), []) =>
      let .isTrue exactRun := (inferInstance : Decidable (next.layout.strength = .allOutcomes))
        | throw (IO.userError "missing all-outcomes proof")
      have allowed : HostPromise.Worlds next.promises world := by
        rw [(GraphState.applyKeepGoing_context run).2, GraphState.init_promises initialized]
        exact admitted
      let pair : CheckedProbePair graph.installed next.layout.installed :=
        ⟨(← IO.ofExcept graph.originalLink).link, ← IO.ofExcept next.layout.link⟩
      let schedule : CheckedSchedule next.promises graph.installed next.layout.installed :=
        ⟨pair, GraphState.applyKeepGoing_baseline run ▸ next.layout.proof⟩
      let .ordered saved := schedule.proof | throw (IO.userError "expected ordered links")
      let source := pair.before.forWorld world next.startupDisplay
      let target := pair.after.forWorld world next.startupDisplay
      match found : graph.before.modules.find? (·.name == entry.name) with
      | none => throw (IO.userError "missing entry")
      | some original =>
        match resolved : EntryExports.resolve original.name source.linked with
        | .error why => throw (IO.userError why)
        | .ok cells =>
          match lookup : cells.lookup "live" with
          | none => throw (IO.userError "missing live binding")
          | some live =>
            if suspend then
              observe source live
              observe target live
            else
              observeSync source live
              observeSync target live
            if !direct then
              if schedule.ordered?.isSome then throw (IO.userError "expected unsupported scope")
              let .error why := transferUnits allowed schedule next.startupDisplay 248
                | throw (IO.userError "accepted unsupported ordered scope")
              unless why == "unsupported ordered machine scope" do throw (IO.userError why)
              let .error why := checkMachineTransfer allowed schedule next.startupDisplay 248
                | throw (IO.userError "transferred unsupported startup")
              unless why == "cannot transfer startup: unsupported ordered machine scope" do
                throw (IO.userError why)
              let deployment : WindowDeployment :=
                {window := {}, startup := {}, checkStartup := true, json := .null}
              let .error refused := next.checkDeploymentStartup deployment
                | throw (IO.userError "deployment accepted without a machine proof")
              unless refused == why do throw (IO.userError refused)
              return ()
            let some _ := saved.allFuel? | throw (IO.userError "lost all-fuel ordered proof")
            let checkpoint := transferUnits allowed schedule next.startupDisplay 248
            let ⟨same⟩ ← IO.ofExcept checkpoint
            let _ ← IO.ofExcept (checkWorldStartup next exactRun allowed)
            match traced : machineTrace 256 0 (unitsOf source.linked) source.ready with
            | .stopped .. => throw (IO.userError "source stopped")
            | .normal _ paused =>
              let parts ← next.checked.parts.mapM fun part => do
                let programs ← IO.ofExcept (EsmSplit.ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
                  next.nodes part.file.source (some part.file.name) part.renames.display)
                pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
                        renames := part.renames } : EsmSplit.ModuleFiles.OutputPart)
              IO.FS.withTempDir fun root => do
                let verdict ← EsmSplit.ModuleFiles.certifyOutput parts (root / "out") (root / "work") fun tree => do
                  let ⟨checked⟩ ← IO.ofExcept (GraphRealization.check input graph next tree)
                  have trace : (machineTrace 256 0 (unitsOf source.linked) source.ready).thenRun (pure ()) =
                      .ok () paused := by rw [traced]; rfl
                  have ⟨_installed, _readback⟩ := GraphState.applyKeepGoing_startupReadback
                    initialized run checked.decoded source target (fuel := 256) same
                    (ending := .ok ()) (final := paused) trace (original := original)
                    (List.mem_of_find?_eq_some found) (cells := cells) resolved (CoreJS.lookup_mem lookup)
                  let actual ← IO.ofExcept (GraphRealization.decode input next tree)
                  let program ← IO.ofExcept (LinkedInput.installTemplates actual next.templates)
                  let link ← IO.ofExcept (checkLink program)
                  let reread := link.forWorld world next.startupDisplay
                  if suspend then observe reread live else observeSync reread live
                  return .ok ()
                IO.ofExcept verdict

public def main : IO Unit := do
  check "40"
  check "39 + 1"
  check "true ? 40 : 41"
  check "((x) => x)(40)"
  check "((x) => x)(...[40])"
  check "({__proto__: null, value: 40}).value"
  check "({__proto__: {value: 40}}).value"
  let read := "(class extends (class { static value = 40 }) { static seed = super.value }).seed"
  -- The getter must see the derived class as its receiver, even for a computed key.
  let getter := "(class extends (class { static get value() { return this.n; } }) " ++
    "{ static n = 40; static seed = super['value'] }).seed"
  let method := "(class extends (class { static value() { return this.n; } }) " ++
    "{ static n = 40; static seed = super.value() }).seed"
  -- The inherited getter runs before the argument, and both it and
  -- the method see the derived receiver despite its own shadowing value.
  let computed := "(class extends (class { static get value() { this.n = 39; return this.add; } }) " ++
    "{ static n = 0; static value = 7; static add(x) { return this.n + x; } " ++
    "static seed = super['value'](this.n === 39 ? 1 : 0) }).seed"
  let write := "(class extends (class {}) { static seed = (super.n = 40) }).seed"
  -- The inherited setter writes to the derived receiver, not the parent.
  let setter := "(class extends (class { static set n(v) { this.value = v; } }) " ++
    "{ static value = 1; static seed = (super['n'] = 40) }).value"
  -- Logical assignment still needs its own short-circuit proof.
  let logical := "(class extends (class {}) { static seed = (super.n ||= 40) }).seed"
  for suspend in [true, false] do
    check read (suspend := suspend)
    check getter (suspend := suspend)
    check method (suspend := suspend)
    check computed (suspend := suspend)
    check write (suspend := suspend)
    check setter (suspend := suspend)
    check logical (direct := false) (suspend := suspend)

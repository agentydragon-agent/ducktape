module

import Operations.CheckpointSelection
import Operations.OrderedPublication
import EsmSplit.CoreJS.Machine
import NativeJs.Input

public section

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

-- Both worlds observe the binding lookup inside start, after the live
-- write. Only the high-density display takes the throwing branch.
private abbrev observed (raises : Bool) : World where
  σ := List String
  init := []
  step := fun _ _ _ s => (.unknown "unexpected primitive", s)
  talk := fun _ s => (.unknown "unexpected call", s)
  hostRef := fun
    | .binding "devicePixelRatio", s =>
      some (.number (if raises then (2.0 : Float) else 1.0).toBits, "called" :: s)
    | _, _ => none

def main : IO Unit := do
  let entry := "entry.mjs"
  let parsed ← IO.ofExcept (NativeJs.resolveSource
    ("const seed = 3; export let live = seed; function start() { live += 1; " ++
     "if (devicePixelRatio > 1) throw live; return live; } " ++
     "export const result = start(); export const done = 1;"))
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let initial ← IO.ofExcept (GraphState.init [] entry input)
  let op := Operation.move ⟨entry, "worker.mjs", [0], .exact []⟩
  let state ← IO.ofExcept ((initial.apply op []).mapError (·.reason))
  let pair ← IO.ofExcept state.savedLinks
  let schedule : CheckedSchedule state.promises state.installed state.layout.installed :=
    ⟨pair, state.layout.proof⟩
  let some ⟨evidence⟩ := schedule.ordered? | throw (IO.userError "expected an ordered machine layout")
  let deployment : WindowDeployment :=
    { window := {devicePixelRatioBits := some (1.0 : Float).toBits}, startup := {},
      checkStartup := true, json := .null }
  match accepted : state.checkDeploymentStartup deployment with
  | .error why => throw (IO.userError why)
  | .ok startup =>
    have verified := startup.readback (actual := .ok state.checked.program) rfl
    have published := GraphState.orderedPublication accepted verified pair evidence
    match found : state.before.modules.find? (·.name == entry) with
    | none => throw (IO.userError "missing entry")
    | some original =>
      for raises in [false, true] do
        let w := observed raises
        let before := pair.before.forWorld w []
        match resolved : EntryExports.resolve original.name before.linked with
        | .error why => throw (IO.userError why)
        | .ok names =>
          let error := if raises then some (Val.num 4) else none
          let run ← IO.ofExcept (MachineCheckpoint.select (Machine.runProgram true w [] 256 state.installed) error)
          let final := run.paused
          have _transfer : ∃ exported, names.Perm exported ∧
              PublicEnding state.layout.installed exported [] error final.out final.world
                (fun a => readCell a final) := by
            obtain ⟨_, exported, _, perm, same⟩ := published.2.2 before original
              (List.mem_of_find?_eq_some found) names resolved
            refine ⟨exported, perm, (same _ _ _ _).mp ⟨final, ⟨256, run.hit, ?_⟩, rfl, rfl, fun _ _ => rfl⟩⟩
            cases error <;> simp [MachineCheckpoint.ending]
          let some cells := exports w startup.candidate | throw (IO.userError "missing exports")
          unless final.world.state == ["called"] && final.out.isEmpty do
            throw (IO.userError "wrong effects")
          for (name, expected) in [("live", some (.num 4 : Val)),
              ("result", if raises then none else some (.num 4)),
              ("done", if raises then none else some (.num 1))] do
            let some addr := cells.lookup name | throw (IO.userError s!"missing export {name}")
            let some cell := final.cellAt addr | throw (IO.userError s!"missing cell {name}")
            unless names.lookup name == some addr && cell.value == expected do
              throw (IO.userError s!"wrong identity, initialization or value of {name}")

end

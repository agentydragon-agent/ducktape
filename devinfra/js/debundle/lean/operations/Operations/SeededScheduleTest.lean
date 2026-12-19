module

import Operations.SeededSchedule
import Operations.SeededCopyWorkload
import EsmSplit.CoreJS.LinkedInput
import EsmSplit.CoreJS.ReadOnceWorld

open CoreJS EsmSplit.Approaches.Operations

private def exampleProgram (rev wrong : Bool) : Program :=
  let names := if rev then ["z", "x", "y"] else ["x", "y", "z"]
  let entry : Module := ⟨"entry", names.map fun x => ⟨x, [(x, x)]⟩, [], [("x", "x"), ("y", "y"), ("z", "z")]⟩
  let init : Module := ⟨"init", [], [(7, .decl .const "other" (.bool false)),
    (4, .decl .const "seed" (.bool true))], [("seed", "seed"), ("other", "other")]⟩
  let reader (x : String) (id : Nat) : Module :=
    let src := if wrong && x == "y" then "other" else "seed"
    ⟨x, [⟨"init", [(src, "alias")]⟩], [(id, .decl .var x (.var "alias"))], [(x, x)]⟩
  ⟨"entry", [entry, init, reader "x" 3, reader "y" 6, reader "z" 1]⟩

private def observe (run : Nat → Program → Res World.probe Unit) (cost : Nat) : IO Unit := do
  for rev in [false, true] do
    let p := exampleProgram rev false
    let .ok mods _ := link p (initialState World.probe p.regions []) | throw (IO.userError "link")
    let ids := (unitsOf mods).map (·.id)
    unless ids == (if rev then [7, 4, 1, 3, 6] else [7, 4, 3, 6, 1]) do throw (IO.userError "wrong schedule")
    for n in [:cost] do
      let .fuel := run n p | throw (IO.userError "completed early")
    let .ok () t := run cost p | throw (IO.userError "threshold")
    let cells ← IO.ofExcept (EntryExports.resolve p.entry mods)
    for x in ["x", "y", "z"] do
      let some a := cells.lookup x | throw (IO.userError "missing export")
      unless t.cellAt a == some ⟨some (.bool true), true⟩ do throw (IO.userError "missed copy")

private def startup : IO Unit := do
  let p ← IO.ofExcept (LinkedInput.installTemplates (exampleProgram false false) [])
  let q ← IO.ofExcept (LinkedInput.installTemplates (exampleProgram true false) [])
  let d : Display := [(⟨4, "seed"⟩, "sharedSeed")]
  let w := readOnceWorld
  have observed : ({} : HostPremises).Satisfied w := by simp [HostPremises.Satisfied]
  let pair ← IO.ofExcept (LinkedBehavior.checkProbePair p q)
  let ⟨cert⟩ ← IO.ofExcept (SeededSchedule.certifyPair pair [7] 4)
  let src ← IO.ofExcept (MachineStartup.produce [] p d 4 observed)
  let ⟨dst, _⟩ := cert.startup (pair.after.forWorld w d) src
  let exports ← IO.ofExcept (EntryExports.resolve q.entry dst.linked.linked)
  unless dst.evaluated.display == d && dst.final.display == d do throw (IO.userError "display")
  for x in ["x", "y", "z"] do
    let some addr := exports.lookup x | throw (IO.userError "missing startup export")
    unless dst.evaluated.cellAt addr == some ⟨some (.bool true), true⟩ &&
        dst.final.cellAt addr == some ⟨some (.bool true), true⟩ do
      throw (IO.userError "startup missed a copy")
  let .error "machine evaluation exhausted" := MachineStartup.produce [] p d 3 observed
    | throw (IO.userError "transferred exhaustion")

-- Slots 0 and 1 write one cell in reverse order. Slot 2 can add a later guard failure.
private def priority : IO Unit := do
  let src : Addr := ⟨1, 0⟩
  let a : Addr := ⟨2, 0⟩
  let b : Addr := ⟨3, 0⟩
  let other : Addr := ⟨4, 0⟩
  let mut failures : Array String := #[]
  for wrong in [false, true] do
    for locked in [false, true] do
      let s : State World.probe := { initialState World.probe 4 [] with cells :=
        #[#[], #[⟨some (.bool true), false⟩], #[⟨some .undef, true⟩],
          #[⟨some .undef, !locked⟩], #[⟨some (.bool true), false⟩]] }
      let rows := fun i =>
        let dest := if i == 9 then b else a
        let read := if i == 9 && wrong then other else src
        let env : Env := {vars := [("s", read), ("d", dest)], this := .undef}
        GuardedSeed.unit i env "d" "s"
      for flipped in [false, true] do
        let xs := [71, 3, 9]
        let ys := if flipped then [3, 71, 9] else xs
        let expected := if wrong || locked then "expected copies of the producer"
          else if flipped then "conflicting copy schedule" else "ok"
        let got := match SeededSchedule.checkSuffix xs ys rows s src with
          | .ok _ => "ok"
          | .error reason => reason
        unless got == expected do
          failures := failures.push s!"wrong={wrong}, locked={locked}, reversed={flipped}: {got} instead of {expected}"
  unless failures.isEmpty do throw (IO.userError (String.intercalate "\n" failures.toList))

public def main : IO Unit := do
  priority
  startup
  let (p, q) := SeededCopyWorkload.programs 256 false
  let ⟨_⟩ ← IO.ofExcept (SeededSchedule.check p q [7] 4)
  let (bad, badTarget) := SeededCopyWorkload.programs 256 true
  let .error "expected copies of the producer" := SeededSchedule.check bad badTarget [7] 4
    | throw (IO.userError "missed wrong last import after scope reuse")
  let ⟨_⟩ ← IO.ofExcept (SeededSchedule.check (exampleProgram false false) (exampleProgram true false) [7] 4)
  let .error "expected copies of the producer" :=
      SeededSchedule.check (exampleProgram false true) (exampleProgram true true) [7] 4
    | throw (IO.userError "different source accepted")
  let .error "candidate prefix" :=
      SeededSchedule.check (LinkedSeedCopies.program false false) (LinkedSeedCopies.program false true) [] 0
    | throw (IO.userError "cycle reached the copy phase")
  observe (runProgram World.probe []) 2
  observe (Machine.runProgram World.probe []) 4

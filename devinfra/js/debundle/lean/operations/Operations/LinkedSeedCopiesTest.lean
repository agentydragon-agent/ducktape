module

import Operations.LinkedSeedCopies
import EsmSplit.CoreJS.LinkedInput

open CoreJS EsmSplit.Approaches.Operations LinkedSeedCopies

-- Keep both import orders and all IDs. Only the right reader changes, to var y = y.
private def differentSource (rev : Bool) : Program :=
  let p := program rev false
  { p with modules := p.modules.map fun m =>
      if m.name == "right" then { m with body := [(2, .decl .var "y" (.var "y"))] } else m }

private def check (run : Nat → Program → Res World.probe Unit) (cost : Nat) : IO Unit := do
  for rev in [false, true] do
    let prog := program rev false
    let .ok mods ready := link prog (initialState World.probe prog.regions []) | throw (IO.userError "link")
    -- In this fixture each declaration gets index 0 in its own region (ID + 1).
    -- These fixed addresses are observations, never inputs to the certificate.
    let publicCells ← IO.ofExcept (EntryExports.resolve prog.entry mods)
    unless publicCells.lookup "x" == some ⟨2, 0⟩ && publicCells.lookup "y" == some ⟨3, 0⟩ do
      throw (IO.userError "wrong entry exports")
    let ids := (unitsOf mods).map (·.id)
    unless ids == (if rev then [0, 2, 1] else [0, 1, 2]) do throw (IO.userError "orders")
    for fuel in [:cost] do
      let .fuel := run fuel prog | throw (IO.userError "early normal")
    let .ok () t := run cost prog | throw (IO.userError "no normal")
    for (c, m) in [(1, false), (2, true), (3, true)] do
      unless t.cellAt ⟨c, 0⟩ == some ⟨some (.bool true), m⟩ do throw (IO.userError "wrong final value")
    unless ready.cellAt ⟨1, 0⟩ == some ⟨none, false⟩ do throw (IO.userError "not TDZ before initializer")
  let late := program false true
  let .ok mods ready := link late (initialState World.probe late.regions [])
    | throw (IO.userError "cycle failed to link")
  unless (unitsOf mods).map (·.id) == [1, 0, 2] && ready.cellAt ⟨1, 0⟩ == some ⟨none, false⟩ do
    throw (IO.userError "cycle must put the left reader before the uninitialized seed's producer")
  let .throw (.error .reference _) t := run 24 late | throw (IO.userError "cycle failed to throw")
  unless t.cellAt ⟨1, 0⟩ == some ⟨none, false⟩ && t.cellAt ⟨2, 0⟩ == some ⟨some .undef, true⟩ &&
      t.cellAt ⟨3, 0⟩ == some ⟨some .undef, true⟩ do throw (IO.userError "TDZ wrote a destination")

private def startup : IO Unit := do
  let p ← IO.ofExcept (LinkedInput.installTemplates (program false false) [])
  let q ← IO.ofExcept (LinkedInput.installTemplates (program true false) [])
  let links ← IO.ofExcept (LinkedBehavior.checkProbePair p q)
  let ⟨c⟩ ← IO.ofExcept (certifyPair links)
  have observed : ({} : HostPremises).Satisfied World.probe := by simp [HostPremises.Satisfied]
  let src ← IO.ofExcept (MachineStartup.produce [] p [] 4 observed)
  let ⟨dst, _⟩ := c.startup links.after src
  let exports ← IO.ofExcept (EntryExports.resolve q.entry dst.linked.linked)
  for name in ["x", "y"] do
    let some addr := exports.lookup name | throw (IO.userError s!"missing export {name}")
    unless dst.evaluated.cellAt addr == some ⟨some (.bool true), true⟩ &&
        dst.final.cellAt addr == some ⟨some (.bool true), true⟩ do
      throw (IO.userError s!"wrong transferred export {name}")
  -- Both evaluators are normal; both machines agree on exhaustion. Neither
  -- observation can replace an actual normal source witness at that bound.
  for prog in [p,q] do
    let .ok () _ := runProgram World.probe [] 3 prog | throw (IO.userError "expected evaluator success")
    let .fuel := beforeJobs World.probe [] 3 prog | throw (IO.userError "expected pre-drain exhaustion")
    let .error "machine evaluation exhausted" := MachineStartup.produce [] prog [] 3 observed |
      throw (IO.userError "exhaustion counted as normal startup")

public def main : IO Unit := do
  startup
  let .error "different source cells" := certify (differentSource false) (differentSource true) |
    throw (IO.userError "expected source address mismatch after alignment")
  let .error "producer not first in source" := certify (program false true) (program true false) |
    throw (IO.userError "accepted late producer in source")
  let .error "candidate is not the swap" := certify (program false false) (program false true) |
    throw (IO.userError "accepted late producer in candidate")
  let ⟨_cert⟩ ← IO.ofExcept (certify (program false false) (program true false))
  check (runProgram World.probe []) 2
  check (Machine.runProgram World.probe []) 4

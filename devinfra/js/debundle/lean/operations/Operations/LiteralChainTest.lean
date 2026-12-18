module

import Operations.LiteralChain

open CoreJS EsmSplit.Approaches.Operations.LiteralChain

private def check (run : Nat → List LinkedUnit → M World.probe Unit) (cost : Nat) : IO Unit := do
  let name := "result"
  let env : Env := { vars := [(name, ⟨1,0⟩)], this := .undef }
  let row (id : Nat) (v : Bool) : LinkedUnit := (id, .decl .const name (.bool v), env)
  -- Deliberately aliased runner inputs, so that traversing the writes in reverse is observable.
  let us := [row 0 true, row 1 false]
  let s : State World.probe := { initialState World.probe 2 [] with
    region := 2, cells := #[#[], #[⟨none, false⟩], #[]] }
  let some xs := check? us | throw (IO.userError "unclassified literals")
  let .ok () empty := run 0 [] s | throw (IO.userError "empty chain exhausted")
  unless empty.region == 2 do throw (IO.userError "empty chain reset the region")
  for n in [:cost] do
    let .fuel := run n us s | throw (IO.userError "nonempty chain completed early")
  let .ok () t := run cost us s | throw (IO.userError "cost grew with chain length")
  unless t.region == 0 && t.cellAt ⟨1,0⟩ == some ⟨some (.bool false), false⟩ &&
      t.cellAt ⟨1,0⟩ == (xs.post s).cellAt ⟨1,0⟩ do throw (IO.userError "wrong last writer")

public def main : IO Unit := do
  check runUnits 2
  check Machine.runUnits 4

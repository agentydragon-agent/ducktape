module

import Operations.GuardedSeedPair

open CoreJS EsmSplit.Approaches.Operations.GuardedSeed

private def check (run : Nat → List LinkedUnit → M World.probe Unit) (cost : Nat) : IO Unit := do
  let src : Addr := ⟨1, 0⟩
  let dx : Addr := ⟨2, 0⟩
  let dy : Addr := ⟨3, 0⟩
  let ex : Env := { vars := [("seed", src), ("x", dx)], this := .undef }
  let ey : Env := { vars := [("imported", src), ("y", dy)], this := .undef }
  let a := unit 0 ex "x" "seed"
  let b := unit 1 ey "y" "imported"
  let init : LinkedUnit := (2, .decl .const "seed" (.num 17), ex)
  let before : State World.probe := { initialState World.probe 3 [] with cells :=
    #[#[], #[⟨none, false⟩], #[⟨some (.num 1), true⟩], #[⟨some (.num 2), true⟩]] }
  let .ok () cut := run cost [init] before | throw (IO.userError "seed initializer failed")
  for order in [[a,b], [b,a]] do
    for fuel in [:cost] do
      let .fuel := run fuel order cut | throw (IO.userError "pair completed early")
    let .ok () t := run cost order cut | throw (IO.userError "pair exhausted")
    unless t.region == 0 && t.cellAt src == some ⟨some (.num 17), false⟩ &&
        t.cellAt dx == some ⟨some (.num 17), true⟩ && t.cellAt dy == some ⟨some (.num 17), true⟩ do
      throw (IO.userError "wrong seed or destinations")
  -- Moving a reader across the initializer loses its guard. Both destinations keep their old values.
  let .throw _ t := run 24 [b,init,a] before | throw (IO.userError "unguarded read completed")
  unless t.cellAt src == before.cellAt src && t.cellAt dx == before.cellAt dx && t.cellAt dy == before.cellAt dy do
    throw (IO.userError "TDZ changed the store")

public def main : IO Unit := do
  check runUnits 2
  check Machine.runUnits 4

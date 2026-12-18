module

import Operations.LiteralGuardFrame
import EsmSplit.CoreJS.LinkWorld

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations LiteralGuardFrame

private abbrev Runner := Nat → List LinkedUnit → M World.probe Unit

private def exercise (run : Runner) (budget : Nat) : IO Unit := do
  let program := Program.single [.decl .const "seed" (.num 11), .decl .const "noise" (.num 7),
    .decl .var "x" (.var "seed")]
  let l ← IO.ofExcept (checkLink program)
  let [seed,noise,copy] := unitsOf l.linked | throw (IO.userError "expected three linked rows")
  let some src := copy.env.vars.lookup "seed" | throw (IO.userError "unresolved seed")
  let some dst := copy.env.vars.lookup "x" | throw (IO.userError "unresolved destination")
  let some writer := ScalarFrames.Write.check? noise | throw (IO.userError "missing literal")
  unless writer.cell ≠ src ∧ writer.cell ≠ dst do throw (IO.userError "expected disjoint cells")
  let .ok () enabled := run budget [seed] l.ready | throw (IO.userError "failed to initialize seed")
  let .ok () reached := run budget [noise] enabled | throw (IO.userError "literal failed")
  unless reached.cellAt src == some ⟨some (.num 11), false⟩ &&
      reached.cellAt dst == some ⟨some .undef, true⟩ do
    throw (IO.userError "unrelated initializer lost the copy guard")
  let .ok () copied := run budget [copy] reached | throw (IO.userError "guarded copy failed")
  unless copied.cellAt dst == some ⟨some (.num 11), true⟩ do throw (IO.userError "wrong copy")

  -- Crossing noise alone preserves the enabled guard. Crossing its producer does not.
  let .throw _ abrupt := run 32 [noise,copy,seed] l.ready | throw (IO.userError "expected TDZ")
  unless abrupt.cellAt dst == some ⟨some .undef, true⟩ do throw (IO.userError "early write")

public def main : IO Unit := do
  exercise runUnits 2
  exercise Machine.runUnits 4

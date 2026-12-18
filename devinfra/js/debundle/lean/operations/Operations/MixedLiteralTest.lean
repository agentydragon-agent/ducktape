module

import Operations.MixedLiteral
import EsmSplit.CoreJS.LinkWorld
import EsmSplit.CoreJS.StateMatch

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private abbrev Runner := Nat → List LinkedUnit → M World.probe Unit

private def exampleRows (run : Runner) (cost : Nat) : IO Unit := do
  let p := Program.single [.decl .const "seed" (.num 11), .decl .const "noise" (.num 7),
    .decl .var "x" (.var "seed"), .throw (.num 5)]
  let link ← IO.ofExcept (checkLink p)
  let [seed,noise,copy,stop] := unitsOf link.linked | throw (IO.userError "missing rows")
  let some x := copy.env.vars.lookup "x" | throw (IO.userError "missing destination")
  let some a := copy.env.vars.lookup "seed" | throw (IO.userError "missing source")
  let some lit := ScalarFrames.Write.check? noise | throw (IO.userError "missing literal")
  unless lit.cell ≠ x ∧ lit.cell ≠ a do throw (IO.userError "expected independent rows")
  let .ok () reached := run cost [seed] link.ready | throw (IO.userError "missing producer")
  for n in [:cost] do
    for rows in [[noise,copy],[copy,noise]] do
      let .fuel := run n rows reached | throw (IO.userError "low fuel changed pair outcome")
  let .ok () st := run cost [noise,copy] reached | throw (IO.userError "literal first")
  let .ok () ts := run cost [copy,noise] reached | throw (IO.userError "copy first")
  unless (StateMatch.probe st ts).isSome && st.cellAt x == some ⟨some (.num 11),true⟩ &&
      (st.cellAt lit.cell).bind Binding.value == some (.num 7) do throw (IO.userError "wrong updates")
  let .throw (.num a1) s1 := run 32 [seed,noise,copy,stop] link.ready | throw (IO.userError "source stop")
  let .throw (.num a2) s2 := run 32 [seed,copy,noise,stop] link.ready | throw (IO.userError "candidate stop")
  unless a1 == 5 && a2 == 5 && (StateMatch.probe s1 s2).isSome do throw (IO.userError "throw mismatch")

  -- The same swap shape with the producer as the literal violates input disjointness.
  let .throw (.error .reference _) early := run 32 [copy,seed,noise] link.ready |
    throw (IO.userError "expected TDZ")
  unless early.cellAt x == some ⟨some .undef,true⟩ && early.cellAt a == some ⟨none,false⟩ do
    throw (IO.userError "TDZ exit changed source or destination")

public def main : IO Unit := do
  exampleRows runUnits 2
  exampleRows Machine.runUnits 4

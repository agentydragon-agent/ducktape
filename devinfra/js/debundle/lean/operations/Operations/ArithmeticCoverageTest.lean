module

import Operations.ArithmeticCoverage
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier EsmSplit.Approaches.Operations ArithmeticPlacement

/-- This is the callback expected by the schedule proof, with coverage
discharged from the actual cached row and no key obligations for its caller. -/
private theorem atInversion {row : Nat → LinkedUnit} {x : ScheduleIndex}
    (ok : x.validate (ArithmeticCoverage.effects row x.sourceKeys.size) = true)
    {P : (Nat → Prop) → State World.probe → Prop}
    (ready : ∀ i ∈ x.source, ∀ E s, SemanticCut.Enabled (ArithmeticCuts.plan ok).edge E i →
      P E s → Nonempty (Budget s [row i]))
    (i) (hi : i ∈ x.source) (j) (hj : j ∈ x.source) (inv : x.rank j < x.rank i)
    (ind : Independent ((ArithmeticCuts.plan ok).effect i) ((ArithmeticCuts.plan ok).effect j)) (E s)
    (ei : SemanticCut.Enabled (ArithmeticCuts.plan ok).edge E i)
    (ej : SemanticCut.Enabled (ArithmeticCuts.plan ok).edge E j) (live : P E s) :
    Comparison s [row i,row j] [row j,row i] :=
  ArithmeticExchange.forPlan (p := ArithmeticCuts.plan ok) ready
    (fun _ _ _ hit {_} b => ArithmeticCoverage.framed row _ hit b) i hi j hj inv ind E s ei ej live

public def main : IO Unit := do
  let src := "export let balance=10; export const fee=4; export const posted=(balance=fee+5); export const observed=balance;"
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",[17,4,41,9],src)])
  let pair ← IO.ofExcept (checkProbePair p p)
  let row := ScalarSchedule.unitAt pair
  let x := ScheduleIndex.ofKeys (AlignedScalarRows.source pair) [17,4,9,41]
  let fx := ArithmeticCoverage.effects row x.sourceKeys.size
  let some ⟨a,hit⟩ := (fx 2).attach | throw (IO.userError "missing nested update")
  unless (row 2).id == 41 && (fx 41).isNone do throw (IO.userError "indexed cache by occurrence ID")
  let some balance := (row 2).env.vars.lookup "balance" | throw (IO.userError "missing inner destination")
  let some dest := (row 2).env.vars.lookup "posted" | throw (IO.userError "missing outer destination")
  unless a.writes == [ScalarSchedule.key balance, ScalarSchedule.key dest] do throw (IO.userError "wrong writes")
  if x.validate fx then throw (IO.userError "nested write crossed the read")
  let dropped := fun i => if i == 2 then some {a with writes := [ScalarSchedule.key dest]} else fx i
  unless x.validate dropped do throw (IO.userError "omitted-write control did not distinguish")
  let .ok () s := runUnits 16 [row 0,row 1] pair.before.ready | throw (IO.userError "source setup")
  let some ⟨h⟩ := ArithmeticPlacement.check? s [row 2] [row 2] | throw (IO.userError "missing reached budget")
  have exercise (hit : fx 2 = some a) : ∃ b : Budget s [row 2], ArithmeticExchange.Frame b a := by
    obtain ⟨_,_,left,_⟩ := h.trace
    obtain ⟨b,_⟩ := ArithmeticFrame.ofTrace left
    exact ⟨b,ArithmeticCoverage.framed row _ hit b⟩
  let _ := exercise hit
  let .ok () late := runUnits 16 [row 2,row 3] s | throw (IO.userError "source run failed")
  let .ok () early := runUnits 16 [row 3,row 2] s | throw (IO.userError "early read failed")
  let some snap := (row 3).env.vars.lookup "observed" | throw (IO.userError "missing observed cell")
  unless (late.cellAt snap).bind (·.value) == some (.num 9) &&
      (early.cellAt snap).bind (·.value) == some (.num 10) do throw (IO.userError "missing changed observation")

  -- The consumer uses a different name for the writer's live export.
  let imported ← IO.ofExcept (AlignedScalarFixture.decode [
    ("main.mjs",[7],"import {balance as view} from './values.mjs'; export const snapshot=view;"),
    ("values.mjs",[31,19],"export let balance=10; export const posted=(balance=15);")])
  let linked ← IO.ofExcept (checkProbePair imported imported)
  let slot := ScalarSchedule.unitAt linked
  let aliasFx := ArithmeticCoverage.effects slot 3
  let some writer := aliasFx 1 | throw (IO.userError "missing writer")
  let some reader := aliasFx 2 | throw (IO.userError "missing alias")
  let some inner := (slot 1).env.vars.lookup "balance" | throw (IO.userError "missing balance")
  let some view := (slot 2).env.vars.lookup "view" | throw (IO.userError "missing imported alias")
  let some outer := (slot 1).env.vars.lookup "posted" | throw (IO.userError "missing capture")
  unless view == inner && inner.index == outer.index && inner.region != outer.region &&
      ScalarSchedule.key inner != ScalarSchedule.key outer && reader.reads == [ScalarSchedule.key view] &&
      writer.writes == [ScalarSchedule.key inner, ScalarSchedule.key outer] do
    throw (IO.userError "lost imported alias or region")

module

import Operations.ArithmeticPrefix
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations ArithmeticPrefix AlignedScalarRows

/-- Instantiate the singleton-step API with an exact starting and ending
probe snapshot. This also exercises a dependent fact indexed by the new slot. -/
private theorem atNext {s row} (b : ArithmeticPlacement.Budget s [row]) {w d n}
    {e m : State w} (eval : runUnits n [row] (linkState w d s) = .ok () e)
    (mach : Machine.runUnits n [row] (linkState w d s) = .ok () m) :
    e = linkState w d b.next ∧ m = linkState w d b.next := by
  let P := fun (E : Nat → Prop) (t : State World.probe) => (¬ E 0 → t = s) ∧ (E 0 → t = b.next)
  let D := fun _ : Nat => False
  have seed : P D s := ⟨fun _ => rfl, False.elim⟩
  have step : Step P D 0 row := by
    rintro t ⟨hs,_⟩
    obtain rfl := hs (fun h => h)
    exact ⟨b, fun h => (h (.inr rfl)).elim, fun _ => rfl⟩
  obtain ⟨_, ⟨_,eq⟩, rfl⟩ := evalStep step (ArithmeticPrefix.initial seed) eval
  obtain ⟨_, ⟨_,same⟩, rfl⟩ := machineStep step (ArithmeticPrefix.initial seed) mach
  rw [eq (.inr rfl), same (.inr rfl)]
  exact ⟨rfl,rfl⟩

/-- The noninitial inversion preserves the entire result even at a bound
where execution never reaches the pair. -/
private theorem afterPrefix {s pre us vs} (b : ArithmeticPlacement.Budget s pre)
    (c : ArithmeticPlacement.Comparison b.next us vs) (w : World) (d : Display) (n : Nat) :
    runUnits n (pre ++ us) (linkState w d s) = runUnits n (pre ++ vs) (linkState w d s) ∧
    Machine.runUnits n (pre ++ us) (linkState w d s) = Machine.runUnits n (pre ++ vs) (linkState w d s) := by
  constructor
  · simp only [OrderedRows.append (runUnits n) (execStmt n) (fun _ _ => rfl) rfl,
      M.bind_apply, b.rows.eval w d n]
    by_cases low : n < b.depth
    · rw [ite_eq_left low]
    · rw [ite_eq_right low]; exact c.runs w d n
  · simp only [OrderedRows.append (Machine.runUnits n) (Machine.execStmt n) (fun _ _ => rfl) rfl,
      M.bind_apply, b.toPrefixBudget.run n w trivial d]
    by_cases low : n < b.threshold
    · rw [ite_eq_left low]
    · rw [ite_eq_right low]; exact c.machine w d n

public def main : IO Unit := do
  let src := "export let balance=10; export const posted=(balance=balance+5); export const area=6*7; export const after=balance;"
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs",[0,1,2,3],src)])
  let pair ← IO.ofExcept (checkProbePair p p)
  let s := pair.before.ready
  let init := row pair 0
  let write := row pair 1
  let left := [row pair 2, row pair 3]
  let right := left.reverse
  if (budget? s [write]).isSome then throw (IO.userError "accepted update before initialization")
  let some b := budget? s [init] | throw (IO.userError "missing initializer")
  let some upd := budget? b.next [write] | throw (IO.userError "missing nested update")
  let some both := budget? s [init,write] | throw (IO.userError "missing prefix")
  let some _ := StateMatch.probe upd.next both.next | throw (IO.userError "inconsistent prefix")
  let some ⟨c⟩ := compare? both.next left right | throw (IO.userError "missing noninitial inversion")
  let _ := afterPrefix both c
  for name in ["balance","posted"] do
    let some cell := write.env.vars.lookup name | throw (IO.userError name)
    let some ⟨some (.num v),_⟩ := both.next.cellAt cell | throw (IO.userError name)
    unless v == 15 do throw (IO.userError s!"wrong {name}")
  match he : runUnits 12 [write] (linkState World.probe [] b.next) with
  | .ok () _ =>
    match hm : Machine.runUnits 12 [write] (linkState World.probe [] b.next) with
    | .ok () _ => have _ := atNext upd he hm; pure ()
    | _ => throw (IO.userError "machine update failed")
  | _ => throw (IO.userError "evaluator update failed")
  let .fuel := Machine.runUnits 11 [write] b.next | throw (IO.userError "wrong machine boundary")
  let .fuel := runUnits 3 [write] b.next | throw (IO.userError "wrong evaluator boundary")
  let .ok () _ := runUnits 4 [write] b.next | throw (IO.userError "wrong evaluator threshold")
  let unknown : LinkedUnit := (42,.expr .undef,write.env)
  if (budget? both.next [unknown]).isSome then throw (IO.userError "accepted unsupported row")

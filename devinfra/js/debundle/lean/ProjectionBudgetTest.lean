module

import EsmSplit.CoreJS.Machine
import EsmSplit.CoreJS.PrefixProjection
import EsmSplit.CoreJS.UnitMatch

open CoreJS CoreJS.LinkedBehavior

/-- The same prepared proof may emit the original row. Its sufficient depth
for string folding is not an all-budget equality of machine configurations. -/
public def main : IO Unit := do
  let stmt := Stmt.decl .const "x" (.binary .add (.str "a") (.str "b"))
  let p : Program := ⟨"main", [⟨"main", [], [(0, stmt)], [("x", "x")]⟩]⟩
  let linked ← IO.ofExcept (checkLink p)
  let rows := unitsOf linked.linked
  let ⟨emit, _, _⟩ := PrefixProjection.prepareRows true [] {} linked.ready rows
  let proposed := emit {}
  let keep := unmatchedUnitIds rows proposed
  let original := emit keep
  unless keep.contains 0 && (sameUnits? original rows).isSome do
    throw (IO.userError "unmatched projection did not retain the real linked row")
  let run := fun n us => Machine.runUnits n us linked.ready
  unless run 4 proposed matches .ok () _ do throw (IO.userError "folded literal did not finish in four ticks")
  unless run 4 original matches .fuel do throw (IO.userError "string addition did not retain its original budget")
  let .ok () a := run 32 original | throw (IO.userError "original did not finish")
  let .ok () b := run 32 proposed | throw (IO.userError "proposal did not finish")
  let some x := (linked.linked.head?).bind (fun row => row.2.vars.lookup "x") | throw (IO.userError "missing export")
  for s in [a, b] do
    unless readCell x s matches .ok (.str "ab") _ do throw (IO.userError "wrong final export")

module

public import Operations.MachineStringAppendPlacement
public import Operations.LexicalExchange

public section

namespace EsmSplit.Approaches.Operations.MachineStringAppendPlacement

open CoreJS CoreJS.LinkedBehavior

/-- At depth three the evaluator reads and writes the same live binding
as the eight-tick machine. The literal addition needs no conversion call. -/
private theorem appendEval {env : Env} {x : Name} {c : Addr} {a b : String} {s : State w}
    (bound : env.vars.lookup x = some c) (live : s.cellAt c = some ⟨some (.str (.text a)), true⟩)
    (k : Nat) :
    execStmt (k+3) env (.expr (.assignOp (.var x) .add (.str (.text b)))) s =
      .ok .normal (s.assign c (.str (.text (a ++ b)))) := by
  have read : readVar env x s = .ok (.str (.text a)) s := by
    simp only [readVar, bound, M.bind_apply, getState, live]
    rfl
  have value : evalExpr (k+2) env (.assignOp (.var x) .add (.str (.text b))) s =
      .ok (.str (.text (a ++ b))) (s.assign c (.str (.text (a ++ b)))) := by
    simp only [evalExpr, evalTarget, pure_bind, getRef, putRef, M.bind_apply, pure, read]
    change (writeVar env x (.str (.text (a ++ b))) >>= _) s = _
    rw [M.bind_apply, SharedPrefix.writeLive bound live]
    rfl
  simp only [execStmt, M.bind_apply, value]
  rfl

private theorem Row.step {s u t} (row : Row s u t) (w : World) (d : Display) (n : Nat) :
    unitStep n u (linkState w d s) = if n < rowDepth u then .fuel else .ok .normal (linkState w d t) := by
  cases row with
  | seed lex r value => exact LexicalExchange.postWrite r lex value w d n
  | @closure id env kind x f dest v t lex bound made =>
    match n with
    | 0 | 1 => cases kind <;> rfl
    | k+2 =>
      rw [ite_eq_right (show ¬k+2 < 2 by omega)]
      have alloc := makeFunc_from_probe made w d
      change makeFunc env f f.display {linkState w d s with region := id+1} = _ at alloc
      cases kind with
      | var => contradiction
      | let_ | «const» =>
        simp only [unitStep, LinkedUnit.env, LinkedUnit.id, LinkedUnit.stmt, runUnit, inRegion_result,
          execStmt, evalExpr, M.bind_apply, alloc, initVar, bound]
        rfl
  | append write =>
    cases write with
    | @append id env x c a b bound live =>
      match n with
      | 0 | 1 | 2 => rfl
      | k+3 =>
        rw [ite_eq_right (show ¬k+3 < 3 by omega)]
        change CoreJS.inRegion id (execStmt (k+3) env _) (linkState w d s) = _
        rw [inRegion_result, appendEval (s := {linkState w d s with region := id+1}) bound live]
        rfl

private theorem Trace.run {s us t} (trace : Trace s us t) (w : World) (d : Display) (n : Nat) :
    runUnits n us (linkState w d s) = if n < depth us then .fuel else .ok () (linkState w d t) := by
  induction trace with
  | nil => simp [depth, runUnits]; rfl
  | @cons _ u _ us _ head tail ih =>
    rw [runUnits_cons_apply, head.step]
    by_cases h : n < rowDepth u
    · simp only [depth, h, Nat.lt_max_iff, true_or, ↓reduceIte]
    · simp only [depth, h, Nat.lt_max_iff, false_or, ↓reduceIte, ih]

theorem Comparison.runs {s us vs} (comparison : Comparison s us vs) (w : World) (d : Display) (n : Nat) :
    runUnits n us (linkState w d s) = runUnits n vs (linkState w d s) := by
  obtain ⟨next, left, right⟩ := comparison.rows
  rw [left.run, right.run, comparison.sameDepth]

end EsmSplit.Approaches.Operations.MachineStringAppendPlacement
end

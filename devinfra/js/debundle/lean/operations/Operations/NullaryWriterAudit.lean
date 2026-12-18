module

public import Operations.NullaryWriter
public import EsmSplit.CoreJS.Eval

public section

namespace EsmSplit.Approaches.Operations.NullaryWriter

open CoreJS CoreJS.LinkedBehavior

theorem Checked.eval (c : Checked s f) (w : World) (d : Display) (fuel : Nat) :
    callFn fuel f .undef [] (linkState w d s) =
      if fuel < c.evalCost then .fuel else .ok c.value (linkState w d c.post) := by
  let t := linkState w d s
  let env := {c.closed with this := Val.undef}
  let old := Val.num c.old
  let newVal := Val.num (c.old+c.delta)
  have read : readVar env c.x t = .ok old t := by
    simp only [readVar, show env.vars.lookup c.x = _ from c.bound, M.bind_apply, getState,
      show t.cellAt c.cell = _ from c.live]
    rfl
  have write := SharedPrefix.writeLive (s := t) (env := env) c.bound c.live newVal
  cases fuel with
  | zero => rfl
  | succ n =>
    trans callFn (n+1) (.obj c.fn) .undef [] (linkState w d s)
    · exact congrArg (fun a => callFn (n+1) a .undef [] (linkState w d s)) c.receiver
    rw [callFn_local (show t.objAt c.fn = _ from c.found) c.plain c.code rfl rfl]
    change (enterFunction _ c.closed .undef [] >>= fun inner =>
      execStmts n inner (body c.x c.delta c.result) >>= Flow.functionResult) t = _
    rw [c.entry w, pure_bind]
    match n with
    | 0 | 1 | 2 | 3 => rfl
    | k+4 =>
      rw [ite_eq_right (show ¬ k+4+1 < c.evalCost by unfold Checked.evalCost; omega)]
      have update : execStmt (k+3) env (.expr (.assignOp (.var c.x) .add (.num c.delta))) t =
          .ok .normal (t.assign c.cell newVal) := by
        change (((readVar env c.x >>= fun prior =>
          applyBinary (callFn (k+1)) .add prior (.num c.delta) >>= fun v =>
          writeVar env c.x v >>= fun _ => pure v) >>= fun _ => pure .normal) t) = _
        simp only [M.bind_apply, read]
        change (match writeVar env c.x newVal t with
          | .ok _ u => Res.ok Flow.normal u
          | .throw v u => .throw v u
          | .unknown why u => .unknown why u
          | .fuel => .fuel
          | .violated p => .violated p) = _
        rw [write]
      change (continueBody (execStmt (k+3) env _) (execStmts (k+3) env [.ret (.num c.result)])
        >>= Flow.functionResult) t = _
      simp only [continueBody, M.bind_apply, update]
      rfl

end EsmSplit.Approaches.Operations.NullaryWriter

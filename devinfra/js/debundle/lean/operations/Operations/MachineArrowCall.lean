module

public import Operations.MachineClosureStep
public import Operations.MachineReadBudget
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.MachineArrowCall

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineDeclaration

variable {w : World} {s t : State w} {env : Env} {arg : Val} {e : Expr}
  {label : DisplayName} {self : Bool} {x : Name} {site : Option (Nat × Nat)}

private def arrow (label : DisplayName) (self : Bool) (x : Name) (e : Expr) (site : Option (Nat × Nat)) :=
  Func.mk label .arrow self [x] [.ret e] site

/-- [FunctionDeclarationInstantiation](https://tc39.es/ecma262/#sec-functiondeclarationinstantiation)
for one simple arrow parameter. The fresh cell shadows the captured environment;
the receiver remains lexical. -/
private theorem enterArrow (closed : Env) {cell : Addr}
    (fresh : newCell ⟨some arg, true⟩ s = .ok cell t) :
    enterFunction (arrow label self x e site) closed .undef [arg] .undef s =
      .ok {closed with vars := (x, cell) :: closed.vars} t := by
  simp [arrow, enterFunction, strictArgumentsBindings, newTargetBindings, enterBlock, parameterBindings,
    fixedParameterBindings, declare, varNamesOf, Stmt.varNames, lexDecls, funDecls, newCells, pure_bind,
    Func.kind, Func.params, Func.body, FuncKind.isArrow]
  change ((newCell ⟨some arg, true⟩ >>= fun a => pure {closed with vars := (x, a) :: closed.vars}) s) = _
  simp only [M.bind_apply, fresh]
  rfl

private theorem invoke {a : Addr} {o : Obj} {closed : Env} {u : State w} {cost : Nat} {v : Val}
    (found : s.objAt a = some o) (plain : o.proxy = none)
    (code : o.code = some (.closure (arrow label self x e site) closed []))
    (entry : enterFunction (arrow label self x e site) closed .undef [arg] .undef s = .ok env u)
    (body : ∀ k n, Machine.run (n+cost) (.expr env e, k) u = Machine.run n (.ret (.val v), k) t)
    (n : Nat) :
    Machine.call (n+cost+5) (.obj a) .undef [arg] s = if n = 0 then .fuel else .ok v t := by
  let f := arrow label self x e site
  have dispatch : Machine.call (n+cost+5) (.obj a) .undef [arg] s =
      (enterFunction f closed .undef [arg] >>= fun scope =>
        (Machine.run (n+cost+4) (.stmts scope [.ret e], []) >>= Ret.flow?) >>= Flow.functionResult) s := by
    simp only [Machine.call, Machine.dispatch, continuation?, getState, found, Option.bind_some, code,
      dispatchCall, dispatchCallWithDeferred, proxyCallTarget, inspectProxy, State.proxyOf, plain,
      M.bind_apply, pure, getNonProxyObj, Option.isSome_none, Bool.false_eq_true, ↓reduceIte]
    rfl
  rw [dispatch, M.bind_apply, entry]
  have run : Machine.run (n+cost+4) (.stmts env [.ret e], []) u =
      Machine.run (n+2) (.ret (.val v), [.retStmt, .stmtsRest env []]) t := by
    rw [show n+cost+4 = n+2+cost+2 by omega]
    exact body _ _
  simp only [M.bind_apply, run]
  cases n <;> rfl

/-- [EvaluateCall](https://tc39.es/ecma262/#sec-evaluatecall) evaluates the callee, then the
single non-spread argument. The nested call must finish before the store runs. -/
private theorem boundary {f : Func} {a : Addr} {m u final : State w} {i j : Nat}
    {v : Val} {kind : DeclKind} {name : Name}
    (made : makeFunc env f f.display s = .ok (.obj a) m)
    (plain : e.argument = (false, e))
    (input : ∀ k n, Machine.run (n+i) (.expr env e, k) m = Machine.run n (.ret (.val arg), k) u)
    (call : ∀ n, Machine.call (n+j+5) (.obj a) .undef [arg] u =
      if n = 0 then .fuel else .ok v t)
    (store : (if kind == .var then writeVar env name v else initVar env name v) t = .ok () final)
    (n : Nat) :
    Machine.execStmt (n+j+9+i+5) env (.decl kind name (.call (.func f) [e])) s =
      if n = 0 then .fuel else .ok .normal final := by
  let k := [Frame.declStmt env kind name]
  let args := Frame.callArgs (.obj a) .undef :: k
  change (Machine.run (n+j+9+i+3) (.expr env (.func f), .callCallee env [e] :: k) >>= Ret.flow?) s = _
  rw [M.bind_apply, MachineClosureStep.expression made, ← M.bind_apply]
  change (Machine.run (n+j+9+i+1) (.args env [e], args) >>= Ret.flow?) m = _
  have head : Machine.run (n+j+9+i+1) (.args env [e], args) m =
      Machine.run (n+j+9+i) (.expr env e, .argHead env false [] :: args) m := by
    change ((Next.over args <$> guarded (enter (hooks w (n+j+9+i)) (.args env [e]))) >>=
      Machine.run (n+j+9+i)) m = _
    rw [Machine.enter, plain]
    rfl
  rw [M.bind_apply, head, input, ← M.bind_apply]
  change (((Next.over k <$> guarded (do give (.val (← Machine.call (n+j+5) (.obj a) .undef [arg])))) >>=
    Machine.run (n+j+5)) >>= Ret.flow?) u = _
  have finish := congrFun (SharedPrefix.finish (w := w) env kind name v (n+j+2)) t
  simp only [M.bind_apply, store] at finish
  by_cases low : n = 0 <;> simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, call, low, ↓reduceIte]
  exact finish

private def operand? (s : State World.probe) (env : Env) : (e : Expr) → Option (Initializer s env e)
  | .func f => MachineClosureStep.initializer? s env f
  | other => MachineReadBudget.initializer? s env other

/-- Only a single return is allowed. Inspect the actual closure after argument evaluation;
the value returned by the body may itself capture the parameter's new cell. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (Budget s u)
  | (id, .decl kind name (.call (.func f) [e]), env) => do
    if normal : e.argument.1 = false then
      have plain : e.argument = (false, e) := by cases e <;> first | rfl | contradiction
      let start := {s with region := id+1}
      match create : makeFunc env f f.display start with
      | .ok (.obj fn) base =>
        let input ← operand? base env e
        let u := input.next
        match found : u.objAt fn with
        | some obj =>
          match proxy : obj.proxy, code : obj.code, fresh : newCell ⟨some input.value, true⟩ u with
          | none, some (.closure (.mk label .arrow self [x] [.ret rhs] site) closed []), .ok cell active =>
            let scope := {closed with vars := (x, cell) :: closed.vars}
            let body ← operand? active scope rhs
            -- Five steps to the argument, four to dispatch, then six for call entry and return.
            let limit := body.cost + input.cost + 15
            budgetFromRun? (fun _ => True) s id env kind name (.call (.func f) [e]) limit body.value body.next (by
              intro w _ d final stored fuel
              let stmt := Stmt.decl kind name (.call (.func f) [e])
              let localState := linkState w d start
              have invokeAt := invoke (s := linkState w d u) (env := scope) (arg := input.value)
                (u := linkState w d active) (e := rhs) (label := label) (self := self) (x := x) (site := site)
                (a := fn) (o := obj) (closed := closed) found proxy code
                (enterArrow closed (newCell_from_probe fresh w d)) (body.run w d)
              have hit := boundary (kind := kind) (name := name) (i := input.cost) (j := body.cost)
                (makeFunc_from_probe create w d) plain (input.run w d) invokeAt stored
              by_cases short : fuel < limit
              · have low : Machine.execStmt fuel env stmt localState = .fuel := by
                  have mono : (Machine.execStmt fuel env stmt : M w Flow) ⊑
                      Machine.execStmt (0+body.cost+9+input.cost+5) env stmt :=
                    M.le_bind ((Suspending.mono _ _ (by unfold limit at short; omega)).run _)
                      (fun _ => M.le_refl _)
                  exact (mono localState).elim (fun h => h) (fun eq => eq.trans ((hit 0).trans (ite_eq_left rfl)))
                rw [ite_eq_left short]; exact low
              · have high := hit (fuel - limit + 1)
                rw [ite_eq_right (Nat.succ_ne_zero _),
                  show fuel - limit + 1 + body.cost + 9 + input.cost + 5 = fuel by unfold limit at short ⊢; omega] at high
                rw [ite_eq_right short]; exact high)
          | _, _, _ => none
        | _ => none
      | _ => none
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineArrowCall

end

module

public import Operations.MachineClosureStep
public import Operations.MachineReadBudget
import Operations.MachineLocalCall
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
  unfold arrow at entry
  rw [MachineLocalCall.dispatchArrow found plain code [arg] (n+cost+4), M.bind_apply, entry]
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

private theorem cutoff {stmt : Stmt} {offset : Nat}
    (hit : ∀ n, Machine.execStmt (n+offset) env stmt s =
      if n = 0 then .fuel else .ok .normal t) (fuel : Nat) :
    Machine.execStmt fuel env stmt s = if fuel < offset+1 then .fuel else .ok .normal t := by
  by_cases short : fuel < offset+1
  · rw [ite_eq_left short]
    have mono : (Machine.execStmt fuel env stmt : M w Flow) ⊑ Machine.execStmt (0+offset) env stmt :=
      M.le_bind ((Suspending.mono _ _ (by omega)).run _) (fun _ => M.le_refl _)
    exact (mono s).elim id (fun eq => eq.trans ((hit 0).trans (ite_eq_left rfl)))
  · rw [ite_eq_right short]
    have high := hit (fuel-offset)
    rwa [ite_eq_right (by omega), Nat.sub_add_cancel (by omega)] at high

open MachineLocalCall in
/-- [CatchClauseEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-catchclauseevaluation)
for a single binding, with an explicit throw and a returning handler.
Replay all three operands in their actual environments and post-states. -/
private theorem caughtBody {first thrown result : Expr} {y : Name} {a b : Addr}
    {m u p q : State w} {v err out : Val} {i j k : Nat}
    (start : ∀ frames n, Machine.run (n+i) (.expr (inner env x a) first, frames) s =
      Machine.run n (.ret (.val v), frames) m)
    (raise : ∀ frames n, Machine.run (n+j) (.expr (inner env x a) thrown, frames) (m.assign a v) =
      Machine.run n (.ret (.val err), frames) u)
    (bindErr : newCell ⟨some err, true⟩ u = .ok b p)
    (finish : ∀ frames n, Machine.run (n+k) (.expr (inner (inner env x a) y b) result, frames) p =
      Machine.run n (.ret (.val out), frames) q)
    (n : Nat) :
    Machine.run (n+k+3+6+j+7+i+2) (.stmts (inner env x a) [
      .decl .let_ x first, .tryCatch (.block [.throw thrown]) (some y) (.block [.ret result])], []) s =
      if n = 0 then .fuel else .ok (.flow (.ret out)) q := by
  let scope := inner env x a
  let handler := Stmt.block [.ret result]
  let rest := [Frame.stmtsRest scope [.tryCatch (.block [.throw thrown]) (some y) handler]]
  change Machine.run (n+k+3+6+j+7+i) (.expr scope first, .declStmt scope .let_ x :: rest) s = _
  rw [start]
  have store : initVar scope x v m = .ok () (m.assign a v) := by
    simp [initVar, scope, inner]
    rfl
  change ((Next.over rest <$> guarded (do initVar scope x v; give (.flow .normal))) >>=
    Machine.run (n+k+3+6+j+6)) m = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, store]
  let tail := [Frame.stmtsRest scope []]
  let frames := Frame.stmtsRest scope [] :: .catch scope (some y) handler :: tail
  change Machine.run (n+k+3+6+j) (.expr scope thrown, .throwStmt :: frames) (m.assign a v) = _
  rw [raise]
  change ((Next.over tail <$> guarded
    (do pure (.stmt (← declare scope [(y, ⟨some err, true⟩)]) handler, []))) >>=
      Machine.run (n+k+3+3)) u = _
  rw [declareOne, bind_assoc]
  simp only [pure_bind, map_eq_pure_bind, guarded, attempt, M.bind_apply, bindErr]
  let caught := inner scope y b
  change Machine.run (n+k+3) (.expr caught result, .retStmt :: .stmtsRest caught [] :: tail) p = _
  rw [show n+k+3 = n+3+k by omega, finish]
  cases n <;> rfl

private def operand? (s : State World.probe) (env : Env) : (e : Expr) → Option (Initializer s env e)
  | .func f => MachineClosureStep.initializer? s env f
  | other => MachineReadBudget.initializer? s env other

open MachineLocalCall in
private def discarded? (s : State World.probe) (id : Nat) (env : Env) (f : Func) :
    Option (Budget s (id, .expr (.call (.func f) []), env)) := do
  let active := {s with region := id+1}
  match made : makeFunc env f f.display active with
  | .ok (.obj fn) base =>
    match found : base.objAt fn with
    | some obj =>
      match plain : obj.proxy, code : obj.code, localCell : newCell ⟨none, true⟩ base with
      | none, some (.closure (.mk name .arrow false [] [.decl .let_ x first,
          .tryCatch (.block [.throw thrown]) (some y) (.block [.ret result])] site) closed []), .ok a t =>
        let scope := inner closed x a
        let init ← operand? t scope first
        let raised ← operand? (init.next.assign a init.value) scope thrown
        match caught : newCell ⟨some raised.value, true⟩ raised.next with
        | .ok b p =>
          let done ← operand? p (inner scope y b) result
          let offset := done.cost + raised.cost + init.cost + 25
          return ⟨offset+1, {done.next with region := 0}, by
            intro fuel w _ d
            let body := [Stmt.decl .let_ x first,
              .tryCatch (.block [.throw thrown]) (some y) (.block [.ret result])]
            have enter : enterFunction (.mk name .arrow false [] body site) closed .undef [] .undef
                (linkState w d base) = .ok scope (linkState w d t) := by
              change (declare closed [(x, ⟨none, true⟩)] >>= fun a => pure a) _ = _
              rw [declareOne, bind_pure, M.bind_apply, newCell_from_probe localCell w d]
              rfl
            have hit (n : Nat) : Machine.execStmt (n+offset) env (.expr (.call (.func f) []))
                (linkState w d active) = if n = 0 then .fuel else .ok .normal (linkState w d done.next) := by
              let m := n+done.cost+3+6+raised.cost+7+init.cost+1
              have call := dispatchArrow (s := linkState w d base) (a := fn) (o := obj) (closed := closed)
                (name := name) (self := false) (params := []) (body := body) (site := site) found plain code [] (m+1)
              have run := caughtBody (env := closed) (x := x) (y := y) (a := a) (b := b)
                (i := init.cost) (j := raised.cost) (k := done.cost) (start := init.run w d)
                (raise := raised.run w d) (bindErr := newCell_from_probe caught w d) (finish := done.run w d) n
              rw [show n+offset = m+8 by unfold m offset; omega, discard, M.bind_apply,
                makeFunc_from_probe made w d]
              simp only [M.bind_apply, call, enter]
              simp only [m, scope, body, run]
              cases n <;> rfl
            simp only [LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
            rw [show ({linkState w d s with region := id+1} : State w) = linkState w d active from rfl,
              cutoff hit fuel]
            by_cases h : fuel < offset+1 <;> simp only [h, ↓reduceIte] <;> rfl⟩
        | _ => none
      | _, _, _ => none
    | _ => none
  | _ => none

/-- Inspect the actual closure after argument evaluation;
the value returned by the body may itself capture the parameter's new cell. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (Budget s u)
  | (id, .expr (.call (.func f) []), env) => discarded? s id env f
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
              have invokeAt := invoke (s := linkState w d u) (env := scope) (arg := input.value)
                (u := linkState w d active) (e := rhs) (label := label) (self := self) (x := x) (site := site)
                (a := fn) (o := obj) (closed := closed) found proxy code
                (enterArrow closed (newCell_from_probe fresh w d)) (body.run w d)
              have hit := boundary (kind := kind) (name := name) (i := input.cost) (j := body.cost)
                (makeFunc_from_probe create w d) plain (input.run w d) invokeAt stored
              change _ = if fuel < body.cost + input.cost + 14 + 1 then _ else _
              apply cutoff
              intro n
              rw [show n + (body.cost + input.cost + 14) = n+body.cost+9+input.cost+5 by omega]
              exact hit n)
          | _, _, _ => none
        | _ => none
      | _ => none
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineArrowCall

end

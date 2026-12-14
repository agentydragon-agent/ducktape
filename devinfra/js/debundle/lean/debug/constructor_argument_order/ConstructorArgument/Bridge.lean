module

public import EsmSplit.CoreJS.Reachability

@[expose] public section

open CoreJS

namespace ConstructorArgument

variable {W : World} {n id : Nat} {env : Env} {x : Name} {f arg : Expr}
  {rest : List LinkedUnit} {s t u z : State W} {ctor v made err : Val}

/-- At zero operand fuel the operand already stops, before the empty tail needs fuel. -/
theorem singleton (one : arg.argument = (false, arg)) :
    evalArgs (W := W) (n + 1) env [arg] = (do
      let v ← evalExpr n env arg
      pure [v]) := by
  cases n with
  | zero => rw [evalArgs]; simp only [one]; rfl
  | succ n => simp only [evalArgs, one, Bool.false_eq_true, ↓reduceIte, pure_bind, List.append_nil]

/-- The first three levels are the declaration, new expression and argument list. -/
theorem shortFuel (lt : n < 3) :
    runUnits n ((id, .decl .var x (.new f [arg]), env) :: rest) s = .fuel := by
  match n with
  | 0 | 1 | 2 => rfl
  | _ + 3 => omega

/-- Each bind guards the next effect; even the region reset requires a successful write. -/
theorem run (one : arg.argument = (false, arg)) :
    runUnits (n + 3) ((id, .decl .var x (.new f [arg]), env) :: rest) s =
      (do
        let ctor ← evalExpr (n + 1) env f
        let v ← evalExpr n env arg
        let made ← constructTarget (n + 1) ctor ctor [v]
        writeVar env x made
        modifyState fun state => { state with region := 0 }
        runUnits (n + 3) rest) { s with region := id + 1 } := by
  rw [runUnits, runUnit, inRegion, execStmt, evalExpr, singleton one]
  simp only [bind_assoc, pure_bind]
  rfl

variable (one : arg.argument = (false, arg))
  (callee : evalExpr (n + 1) env f { s with region := id + 1 } = .ok ctor t)
include one callee

/-- Substitute any operand evaluation, including an abrupt one, in the post-callee state. -/
theorem argumentResult {r : Res W Val} (operand : evalExpr n env arg t = r) :
    runUnits (n + 3) ((id, .decl .var x (.new f [arg]), env) :: rest) s =
      match r with
      | .ok value state =>
        (do
          let result ← constructTarget (n + 1) ctor ctor [value]
          writeVar env x result
          modifyState fun state => { state with region := 0 }
          runUnits (n + 3) rest) state
      | .throw e state => .throw e state
      | .unknown why state => .unknown why state
      | .fuel => .fuel
      | .violated promise => .violated promise := by
  rw [run one, M.bind_apply, callee]
  cases r <;> simp only [M.bind_apply, operand]

theorem argumentStops {why : UnknownReason} (operand : evalExpr n env arg t = .unknown why u) :
    runUnits (n + 3) ((id, .decl .var x (.new f [arg]), env) :: rest) s = .unknown why u := by
  rw [argumentResult one callee operand]

theorem argumentThrows (operand : evalExpr n env arg t = .throw err u) :
    runUnits (n + 3) ((id, .decl .var x (.new f [arg]), env) :: rest) s = .throw err u := by
  rw [argumentResult one callee operand]

variable (operand : evalExpr n env arg t = .ok v u)
include operand

/-- Construction starts in the operand's state. Its own effects survive a throw too. -/
theorem constructorThrows (failure : constructTarget (n + 1) ctor ctor [v] u = .throw err z) :
    runUnits (n + 3) ((id, .decl .var x (.new f [arg]), env) :: rest) s = .throw err z := by
  simp only [argumentResult one callee operand, M.bind_apply, failure]

/-- Check writability after construction, then resume the suffix with the full unit budget. -/
theorem resume {cell : Addr} {old : Val}
    (built : constructTarget (n + 1) ctor ctor [v] u = .ok made z)
    (linked : env.vars.lookup x = some cell)
    (writable : z.cellAt cell = some ⟨some old, true⟩) :
    runUnits (n + 3) ((id, .decl .var x (.new f [arg]), env) :: rest) s =
      runUnits (n + 3) rest { z.assign cell made with region := 0 } := by
  simp only [argumentResult one callee operand, M.bind_apply, built, writeVar, linked, getState, writable]
  rfl

end ConstructorArgument

end

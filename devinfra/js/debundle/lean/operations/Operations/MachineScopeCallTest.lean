module

import Operations.MachineScopeCheck

public section

open CoreJS EsmSplit.Approaches.Operations.MachineScope

private def fn (params : List Name) (body : Stmt) : Expr :=
  .func (.mk (.fixed "") .normal false params [body])

private theorem scopedFn {params : List Name} {body : Stmt} : Scoped (fn params body) := by
  intro w e e' agree k l ret
  exact EsmSplit.Approaches.Operations.OrderedGlobalRead.Immediate.eval (.inlineFunc agree) ret

-- Run exactly the expression covered by the supplied scope proof.
private def run (a : Expr) (_ : Scoped a) : Res World.probe Machine.Ret :=
  Machine.run true 128 (.expr ⟨[], .undef, none⟩ a, []) (initialState World.probe 1 [])

private def expectThrow (a : Expr) (expected : Float) : IO Unit := do
  let some ⟨proof⟩ := check a | throw <| IO.userError "scope checker rejected new"
  let .throw (.num err) _ := run a proof | throw <| IO.userError "expected a numeric throw"
  unless err == expected do throw <| IO.userError s!"expected {expected}, got {err}"

private def savedConstructor : IO Unit := do
  let ctor := fn ["x"] (.expr (.assign (.member .this (.str "value")) (.var "x")))
  let rebind := Func.mk (.fixed "") .normal false [] [
    .expr (.assign (.var "C") (.num 0)), .ret (.num 7)]
  let expr := Expr.new (.var "C") [.get (.var "source") (.str "x")]
  unless (check expr).isSome do throw <| IO.userError "scope checker rejected argument read"
  let program := Program.single [
    .decl .let_ "C" ctor,
    .decl .const "source" (.obj [.getter (.str "x") rebind]),
    .decl .const "result" expr,
    .throw (.get (.var "result") (.str "value"))]
  let .throw (.num v) _ := Machine.runProgram true World.probe [] 256 program
    | throw <| IO.userError "lost constructor across argument getter"
  unless v == 7 do throw <| IO.userError "wrong constructed receiver or argument"

def main : IO Unit := do
  let invoke := fn ["f"] (.ret (.call (.var "f") []))
  let callback := fn [] (.ret (.num 7))
  let .ok (.val (.num value)) _ := run (.call invoke [callback])
      (Scoped.call scopedFn (.cons rfl scopedFn .nil))
    | throw <| IO.userError "function argument"
  unless value == 7 do throw <| IO.userError "callback result"

  let first := Expr.call (fn [] (.throw (.num 1))) []
  let second := Expr.call (fn [] (.throw (.num 2))) []
  let .throw (.num err) _ := run (.call first [second])
      (Scoped.call (Scoped.call scopedFn .nil) (.cons rfl (Scoped.call scopedFn .nil) .nil))
    | throw <| IO.userError "callee must throw"
  unless err == 1 do throw <| IO.userError "evaluated argument after callee throw"

  let outer := fn [] (.throw (.num 3))
  let .throw (.num err) _ := run (.call outer [second, first])
      (Scoped.call scopedFn (.cons rfl (Scoped.call scopedFn .nil)
        (.cons rfl (Scoped.call scopedFn .nil) .nil)))
    | throw <| IO.userError "nested argument must throw"
  unless err == 2 do throw <| IO.userError "argument order or invocation after throw"

  savedConstructor
  expectThrow (.new first [second]) 1
  expectThrow (.new outer [second, first]) 2
  expectThrow (.new outer []) 3
  expectThrow (.new (.num 0) [second]) 2
  let invalid := Expr.new (.num 0) []
  let some ⟨proof⟩ := check invalid | throw <| IO.userError "scope checker required a constructor"
  let .throw (.error .type _) _ := run invalid proof
    | throw <| IO.userError "expected TypeError for non-constructor"
  unless (check (.new (.var "C") [.spreadArg (.var "xs")])).isNone do
    throw <| IO.userError "accepted spread without an iterator proof"

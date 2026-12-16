module

import Operations.OrderedObject

open CoreJS EsmSplit.Approaches.Operations
open MachineScope

private def record : Expr :=
  .obj [.init (.var "key") (.var "initial"),
        .init (.var "alias") (.get (.var "source") (.var "key"))]

private theorem named (x : Name) : Scoped (.var x) := by
  intro w e e' agree k l ret
  exact OrderedGlobalRead.Immediate.eval (.named (agree.vars x (by simp [Expr.free]))) ret

-- Neither the alias between computed keys nor the getter's behavior is
-- a premise of the initializer proof.
example : Scoped record :=
  Scoped.obj (.cons (named _) (named _) (.cons (named _) (Scoped.get (named _) (named _)) .nil))

example : Scoped (.obj []) := Scoped.obj .nil

-- A prototype setter is not a data field, even with an ordinary value.
example (value : Expr) : ¬ Fields [.proto value] := by
  intro fields
  cases fields

private def spread : Expr :=
  .obj [.init (.var "key") (.var "initial"), .spread (.var "source"),
    .init (.str "after") (.prim .log [.str "tail"])]

private def exercise (raises : Bool) (copy : Bool) : IO Unit := do
  let getter := Func.mk (.fixed "") .normal false []
    [.expr (.prim .log [.str "getter"]),
     if raises then .throw (.num 9) else .ret (.get .this (.str "value"))]
  let program := Program.single [
    .decl .const "key" (.str "count"),
    .decl .const "alias" (.var "key"),
    .decl .const "initial" (.num 1),
    .decl .const "source" (.obj [.getter (.str "count") getter, .init (.str "value") (.num 7)]),
    .decl .const "result" (if copy then spread else record),
    .throw (.get (.var "result") (.var "key"))]
  let .throw (.num v) final := Machine.runProgram true World.probe [] 128 program
    | throw (IO.userError "missing getter outcome")
  let effects := if copy && !raises then #["getter", "tail"] else #["getter"]
  unless final.out == effects do throw (IO.userError "wrong getter order or tail after a throw")
  unless v == (if raises then 9 else 7) do
    throw (IO.userError "lost the overwrite or swallowed the getter's exception")

public def main : IO Unit := do
  for copy in [false, true] do
    exercise false copy
    exercise true copy

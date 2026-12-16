module

import Operations.MachineSchedule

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

private def prototypeLiteral (operand : Expr) : Expr :=
  .obj [.proto operand, .init (.str "__proto__") (.num 2),
    .init (.str "after") (.prim .log [.str "tail"])]

private def prototypeRead : Expr := .get (.var "source") (.str "base")

private def prototypeScopes : IO Unit := do
  let units (operand : Expr) (visible outer : Addr) : List LinkedUnit :=
    [(0, .expr (prototypeLiteral operand),
      { vars := [("source", visible), ("source", outer)], this := .undef })]
  let source : Addr := ⟨1, 0⟩
  let hidden : Addr := ⟨1, 1⟩
  let other : Addr := ⟨1, 2⟩
  let accepts (operand : Expr) (visible outer : Addr) :=
    (MachineExchange.checkOrdered (units operand source hidden) (units operand visible outer)).isOk
  unless accepts prototypeRead source other do
    throw (IO.userError "a shadowed binding blocked the prototype read")
  if accepts prototypeRead other hidden then
    throw (IO.userError "accepted a redirected prototype read")
  -- A suspended property definition can retain even the shadowed binding.
  let pause := Expr.prim .awaitValue [prototypeRead]
  unless accepts pause source hidden do
    throw (IO.userError "rejected an unchanged suspended frame")
  if accepts pause source other then
    throw (IO.userError "accepted a different suspended property frame")

private def prototype (raises : Bool) : IO Unit := do
  let getter := Func.mk (.fixed "") .normal false []
    [.expr (.prim .log [.str "prototype"]),
     if raises then .throw (.num 9) else .ret (.var "parent")]
  let result := Expr.var "result"
  let program := Program.single [
    .decl .const "parent" (.obj [.init (.str "inherited") (.num 5)]),
    .decl .const "source" (.obj [.getter (.str "base") getter]),
    .decl .const "result" (prototypeLiteral prototypeRead),
    .throw (.binary .add (.get result (.str "inherited")) (.get result (.str "__proto__")))]
  let .throw (.num v) final := Machine.runProgram World.probe [] 128 program
    | throw (IO.userError "lost prototype or computed data property")
  unless final.out == (if raises then #["prototype"] else #["prototype", "tail"]) do
    throw (IO.userError "wrong prototype getter order")
  unless v == (if raises then 9 else 7) do throw (IO.userError "wrong prototype outcome")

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
  let .throw (.num v) final := Machine.runProgram World.probe [] 128 program
    | throw (IO.userError "missing getter outcome")
  let effects := if copy && !raises then #["getter", "tail"] else #["getter"]
  unless final.out == effects do throw (IO.userError "wrong getter order or tail after a throw")
  unless v == (if raises then 9 else 7) do
    throw (IO.userError "lost the overwrite or swallowed the getter's exception")

public def main : IO Unit := do
  prototypeScopes
  prototype false
  prototype true
  for copy in [false, true] do
    exercise false copy
    exercise true copy

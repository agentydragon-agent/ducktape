module

import Operations.Graph
import Operations.MachineScopeCheck
import Operations.OrderedMachine
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations
open MachineScope

private def isFunction (name : String) (stmt : Stmt) : Bool :=
  match stmt with
  | .funDecl f => f.name == name
  | _ => false

private def checkChangedScope : IO Unit := do
  let source := "const spare = 1; const keeper = 7; function outer() { function nested() { return keeper; } return nested(); } const result = outer(); export { result };"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [] entry.name input)
  let move := Operation.move ⟨entry.name, "pad.mjs", [0], .exact []⟩
  let next ← IO.ofExcept ((graph.apply move []).mapError (·.reason))
  let pair ← IO.ofExcept (checkProbePair graph.installed next.layout.installed)
  let rows := OrderedMachine.scheduleRows pair
  unless (sameUnits? rows.before.units rows.after.units).isSome &&
      OrderedMachine.compatible rows.before.units rows.after.units do
    throw (IO.userError "the accepted moved graph lost its ordered scope evidence")
  let beforeUnits := unitsOf pair.before.linked
  let afterUnits := unitsOf pair.after.linked
  let some beforeOuter := beforeUnits.find? (fun unit => isFunction "outer" unit.stmt)
    | throw (IO.userError "source link lost the outer function")
  let some afterOuter := afterUnits.find? (fun unit => isFunction "outer" unit.stmt)
    | throw (IO.userError "moved link lost the outer function")
  unless beforeOuter.env != afterOuter.env do
    throw (IO.userError "moving the unrelated initializer did not change the function scope")
  let .funDecl beforeFunction := beforeOuter.stmt
    | throw (IO.userError "source function declaration changed shape")
  let .funDecl afterFunction := afterOuter.stmt
    | throw (IO.userError "moved function declaration changed shape")
  let some beforeNested := beforeFunction.body.find? (isFunction "nested")
    | throw (IO.userError "source function body lost its hoisted function")
  let some afterNested := afterFunction.body.find? (isFunction "nested")
    | throw (IO.userError "moved function body lost its hoisted function")
  unless supported beforeNested do
    throw (IO.userError "scope checker rejected a parsed function declaration")
  let beforeScope : LinkedUnit := (beforeOuter.id, beforeNested, beforeOuter.env)
  let afterScope : LinkedUnit := (afterOuter.id, afterNested, afterOuter.env)
  unless OrderedMachine.compatible [beforeScope] [afterScope] do
    throw (IO.userError "ordered machine rejected an irrelevant scope change")
  let .funDecl nestedFunction := afterNested
    | throw (IO.userError "nested function declaration changed shape")
  let some capturedName := nestedFunction.free.head?
    | throw (IO.userError "nested function did not retain its outer capture")
  let some resultCell := afterOuter.env.vars.lookup "result"
    | throw (IO.userError "function scope lost the result binding")
  unless afterOuter.env.vars.lookup capturedName != some resultCell do
    throw (IO.userError "test's replacement cell aliases the captured binding")
  let wrongCapture : LinkedUnit := (afterOuter.id, afterNested,
    { afterOuter.env with vars := (capturedName, resultCell) :: afterOuter.env.vars.filter (·.1 != capturedName) })
  if (sameUnits? [beforeScope] [wrongCapture]).isSome then
    throw (IO.userError "ordered link ignored a changed function capture")
  let .ok () sourceRun := Machine.runProgram World.probe [] 256 graph.installed
    | throw (IO.userError "source program with a hoisted function did not complete")
  let .ok () movedRun := Machine.runProgram World.probe [] 256 next.layout.installed
    | throw (IO.userError "moved program with a hoisted function did not complete")
  let .ok (.num 7) _ := readVar beforeOuter.env "result" sourceRun
    | throw (IO.userError "source function setup or call returned the wrong value")
  let .ok (.num 7) _ := readVar afterOuter.env "result" movedRun
    | throw (IO.userError "moved function setup or call returned the wrong value")

public def main : IO Unit := checkChangedScope

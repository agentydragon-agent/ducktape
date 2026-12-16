module

import Operations.OperationLog
import Operations.StartupTransfer
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

/-- Read the same source and move as the CLI. An evaluator exchange followed
by successful startup would give the same public verdict. -/
public def main (args : List String) : IO Unit := do
  let [file, recipe] := args | throw (IO.userError "expected source and recipe")
  let parsed ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile file))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program (some parsed.writtenImports.toList))
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [.ecmascript] entry.name input)
  let json ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile recipe))
  let [op] ← IO.ofExcept (Operation.parseLog json) | throw (IO.userError "expected one move")
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let layout : CheckedSchedule next.promises next.installed next.layout.installed :=
    ⟨← IO.ofExcept next.savedLinks, next.layout.proof⟩
  let .admitted .. := layout.proof | throw (IO.userError "expected contract-scoped machine placement")
  let world := HostPremises.ecmascript.specialize World.probe
  let ⟨admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
    (HostPremises.satisfied_specialize HostPremises.ecmascript World.probe) next.promises)
  let .admitted _ _ same ← IO.ofExcept (decideTransfer admitted layout [] 0)
    | throw (IO.userError "lost constructor evidence at startup")
  let source := layout.pair.before
  let units := OrderedMachine.active source
  let isAux := fun (u : LinkedUnit) => u.stmt matches .decl _ "aux" _
  let some aux := units.find? isAux | throw (IO.userError "missing constructor")
  let some before := MachinePrefix.prefixBudget? source.ready (units.takeWhile fun u => !isAux u)
    | throw (IO.userError "unexpected effect before constructor")
  let step := MachineConstruction.budget? next.promises before.next
  let some plan := step aux | throw (IO.userError "missing construction budget")
  let factory := aux.stmt matches .decl _ _ (.call ..)
  let cost := if factory then 27 else 14
  unless plan.threshold == cost do throw (IO.userError "wrong constructor cost")
  have _short := same world admitted [] (cost-1)
  have _enough := same world admitted [] cost
  let active := linkState world [] before.next
  let .fuel := Machine.runUnits (cost-1) [aux] active | throw (IO.userError "finished below threshold")
  let .ok () actual := Machine.runUnits cost [aux] active | throw (IO.userError "constructor did not finish")
  let .ok (.obj a) _ := readVar aux.env "aux" actual | throw (IO.userError "missing result")
  let .ok (.obj b) _ := readVar aux.env "aux" plan.next | throw (IO.userError "missing predicted result")
  let some obj := actual.objAt a | throw (IO.userError "missing RegExp")
  let .regexp data := obj.kind | throw (IO.userError "wrong object kind")
  let region := aux.id + 1
  let cells := before.next.cells[region]!.size + (if factory then 1 else 0)
  unless a == b && a.region == region && data == ⟨"x", ""⟩ && actual.cells[region]!.size == cells &&
      plan.next.cells[region]!.size == cells do throw (IO.userError "wrong instance or parameter allocation")
  if (MachineConstruction.budget? [] before.next aux).isSome then throw (IO.userError "unlicensed read")
  let changed (e : Expr) : LinkedUnit := (aux.id, .decl .var "aux" e, aux.env)
  for bad in [Expr.new (.var "RegExp") [.str "x"], .new (.prim (.globalRef "RegExp") []) [.str "["],
      .new (.prim (.globalRef "RegExp") []) [.call (.var "read") []]] do
    if (step (changed bad)).isSome then throw (IO.userError "accepted unsupported construction")
  if factory then
    let .ok () rebound := writeVar aux.env "build" .null before.next | throw (IO.userError "rebind")
    let budget := MachineConstruction.budget? next.promises rebound
    if (budget (changed (.call (.var "build") [.str "x"]))).isSome then
      throw (IO.userError "accepted replaced factory")
    if aux.stmt matches .decl _ _ (.call (.var "saved") _) then
      if (budget aux).isNone then throw (IO.userError "lost saved factory")

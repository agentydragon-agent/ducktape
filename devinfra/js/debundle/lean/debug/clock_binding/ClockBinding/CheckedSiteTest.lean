module

import ClockBinding.Consumer
import EsmSplit.CoreJS.SyntaxMatch
import EsmSplit.ModuleFiles
import Operations.Graph

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink
open EsmSplit.Approaches.Operations ClockBinding

private def parse (source : String) : IO GraphState := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [] "entry.mjs" input)

private def splitSeed : MoveOperation :=
  {source := "entry.mjs", target := "seed.mjs", units := [0]}

private def check (p q : Program) (links : OrderedLinks p q) : IO Unit := do
  unless q.modules.length == 2 do throw (IO.userError "expected the seed module and its importing entry")
  let probe ← IO.ofExcept (checkLink p)
  let linked := probe.forWorld World.probe []
  if root : linked.ready.region = 0 then
    match cut : executableUnits linked with
    | [(id, .decl .const x init, env), (uid, .decl .const result (.var alias), consumer)] =>
      let some ⟨eq⟩ := SyntaxMatch.exprEq init ClockBinding.now
        | throw (IO.userError "the initializer did not lower to a direct Date.now call")
      let units : List LinkedUnit := [(id, .decl .const x ClockBinding.now, env),
        (uid, .decl .const result (.var alias), consumer)]
      have hit : Reached p [] 0 units linked.ready :=
        ⟨linked, [], root, by rw [cut, eq]; rfl, rfl⟩
      have moved := hit.transfer links
      have _sameRun := hit.run.trans moved.run.symm
      let some a := env.vars.lookup x | throw (IO.userError "missing seed cell")
      let some b := consumer.vars.lookup result | throw (IO.userError "missing consumer cell")
      unless consumer.vars.lookup alias == some a && a.region != b.region &&
          linked.ready.cellAt a == some ⟨none, false⟩ && linked.ready.cellAt b == some ⟨none, false⟩ do
        throw (IO.userError "expected two fresh cells and a linked read of the seed")
    | _ => throw (IO.userError "expected a clock initializer followed by its consumer")
  else throw (IO.userError "link did not reach the root region")

public def main : IO Unit := do
  let state ← parse "const seed = Date.now(); export const result = seed;"
  match accepted : state.apply (.move splitSeed) [] with
  | .error refusal => throw (IO.userError refusal.reason)
  | .ok moved =>
    if ordered : (moved.layout.proof matches .ordered _) = true then
      check state.installed moved.layout.installed (GraphState.apply_orderedLinks accepted ordered)
    else throw (IO.userError "expected an ordered link")

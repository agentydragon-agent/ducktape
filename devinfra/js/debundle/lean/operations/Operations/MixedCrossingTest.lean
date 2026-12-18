module

import Operations.MixedCrossing
import Operations.AlignedScalarFixture
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows

private def mixed : IO Unit := do
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs", [0,1,2,3],
    "const a = 2; var idle; const b = 3; export const result = a + b;")])
  let q ← IO.ofExcept (AlignedScalarFixture.decode [
    ("main.mjs", [1,3], "import {a,b} from './values.mjs'; var idle; export const result = a + b;"),
    ("values.mjs", [2,0], "export const b = 3; export const a = 2;")])
  let pair ← IO.ofExcept (checkProbePair p q)
  unless source pair == [0,1,2,3] && target pair == [2,0,1,3] do throw (IO.userError "unexpected DFS order")
  let .error "conflicting schedule" := ScalarSchedule.check pair | throw (IO.userError "expected inert barrier")
  unless MixedCrossing.active (row pair) (source pair) != MixedCrossing.active (row pair) (target pair) do
    throw (IO.userError "expected two active rows to cross")
  let ⟨h⟩ ← IO.ofExcept (MixedCrossing.check pair)
  let exact := h.exactLayout [.ecmascript]
  have _all := exact.allOutcomes
  let normal ← IO.ofExcept (ScalarStartup.source p [])
  have _both := ScalarStartup.transfer exact normal (h.checkpoint _ _ _)
  for prog in [p,q] do
    let .ok () final := Machine.runProgram ScalarStartup.world [] 128 prog | throw (IO.userError "startup failed")
    let link ← IO.ofExcept (checkLink prog)
    let api ← IO.ofExcept (EntryExports.resolve prog.entry link.linked)
    let some cell := api.lookup "result" | throw (IO.userError "no result")
    let .ok (.num 5) _ := readCell cell final | throw (IO.userError "wrong result")

  let bad ← IO.ofExcept (AlignedScalarFixture.decode [
    ("main.mjs", [0,1,3,2], "const a = 2; var idle; export const result = a + b; const b = 3;")])
  let early ← IO.ofExcept (checkProbePair p bad)
  let .error "active order conflict" := MixedCrossing.check early | throw (IO.userError "accepted early read")

private def firstTick : IO Unit := do
  let pause : Nat × Stmt := (0, .expr (.prim (.await .discard) [.var "x"]))
  let idle : Nat × Stmt := (1, .varDecl "idle")
  let a : Nat × Stmt := (2, .decl .const "a" (.num 2))
  let b : Nat × Stmt := (3, .decl .const "b" (.num 3))
  -- Keep the scope of the pause fixed while both active and inert rows move.
  let prog (order : List String) : Program :=
    ⟨"entry", [⟨"entry", order.map (fun m => ⟨m, []⟩), [], []⟩,
      ⟨"pause", [], [pause, (4, .varDecl "x")], []⟩, ⟨"idle", [], [idle], []⟩,
      ⟨"a", [], [a], []⟩, ⟨"b", [], [b], []⟩]⟩
  let p := prog ["pause","a","idle","b"]
  let q := prog ["idle","pause","b","a"]
  let pair ← IO.ofExcept (checkProbePair p q)
  discard <| IO.ofExcept (AlignedScalarRows.check pair)
  unless (MixedCrossing.slots pair).validate (ScalarSchedule.effect ∘ MixedCrossing.unitAt pair) do
    throw (IO.userError "expected the active scan to pass")
  let .error "different first machine transition" := MixedCrossing.check pair | throw (IO.userError "missed the pause")
  let .unknown .. := beforeJobs World.probe [] 1 p | throw (IO.userError "expected stopped await")
  let .fuel := beforeJobs World.probe [] 1 q | throw (IO.userError "expected fuel")
  for r in [p,q] do
    let .fuel := beforeJobs World.probe [] 0 r | throw (IO.userError "nonempty schedule completed at zero")

  let tailPair ← IO.ofExcept (checkProbePair p (prog ["pause","b","a","idle"]))
  let ⟨h⟩ ← IO.ofExcept (MixedCrossing.check tailPair)
  have _sameStop := h.checkpoint World.probe [] 1

public def main : IO Unit := do
  mixed
  firstTick

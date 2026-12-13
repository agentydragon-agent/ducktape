module

import Operations.Graph
import EsmSplit.CoreJS.LinkedBehavior
import EsmSplit.CoreJS.Run
import NativeJs.Input

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

private def replyWorld (throwReply : Bool) : World where
  σ := Nat × List Bool
  init := (0, [])
  step := fun _ _ _ state => (.unknown "unexpected primitive call", state)
  hostRef := fun
    | .binding "oracle", state => some (.identity "oracle", state)
    | _, _ => none
  talk := fun
    | .host "oracle" (.prim .undef) [.handle k] false, (calls, trace) =>
      if throwReply && calls == 1 then
        (.throw (.prim (.str "oracle failed")), (calls + 1, trace ++ [true]))
      else
        (.call (.handle k) (.prim .undef) [], (calls + 1, trace ++ [true]))
    | .value (.prim (.bool value)), state => (.done (.prim (.bool value)), state)
    | .threw _, state => (.throw (.prim (.str "callback failed")), state)
    | _, state => (.unknown "unexpected initializer conversation", state)

private def parseGraph (source : String) : IO GraphState := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [] file.name input)

private def sourceText (secondCallbackReadsMovedVar : Bool) : String :=
  "export let live = false; " ++
    "function first() { live = true; return live; } " ++
    (if secondCallbackReadsMovedVar then
      "function second() { live = moved; return live; } "
    else
      "function second() { live = false; return live; } ") ++
    "export const firstResult = oracle(first); export const secondResult = oracle(second); " ++
    "var moved = undefined; export const seen = live;"

private def moveVar (graph : GraphState) : Operation :=
  .move ⟨graph.entry, "moved.mjs", [5], .exact []⟩

private def checkReply (throwReply : Bool) (graph moved : GraphState) : IO Unit := do
  let world := replyWorld throwReply
  match moved.layout.proof with
  | .ordered _ | .behavioral .runs _ => pure ()
  | .behavioral _ _ => throw (IO.userError "the undefined var move lost all-outcome exactness")
  let original := runProgram world [] 80 graph.installed
  let candidate := runProgram world [] 80 moved.layout.installed
  match original, candidate with
  | .ok () originalFinal, .ok () candidateFinal =>
    let originalTrace : List Bool := originalFinal.world.state.2
    let candidateTrace : List Bool := candidateFinal.world.state.2
    unless originalTrace == candidateTrace do
      throw (IO.userError "the moved graph changed the normal host dialogue")
  | .throw (.str "oracle failed") originalFinal, .throw (.str "oracle failed") candidateFinal =>
    let originalTrace : List Bool := originalFinal.world.state.2
    let candidateTrace : List Bool := candidateFinal.world.state.2
    unless originalTrace == candidateTrace do
      throw (IO.userError "the moved graph changed the throwing host dialogue")
  | _, _ => throw (IO.userError "the moved graph changed the host completion kind")
  let movedLink ← IO.ofExcept (checkLink moved.layout.installed)
  let movedLinked := movedLink.forWorld world []
  let some (_, cells) := movedLinked.linked.find? (fun (m, _) => m.name == moved.layout.installed.entry)
    | throw (IO.userError "missing moved entry")
  let some live := cells.vars.lookup "live" | throw (IO.userError "missing live binding")
  let some firstResult := cells.vars.lookup "firstResult" | throw (IO.userError "missing first result binding")
  let some secondResult := cells.vars.lookup "secondResult" | throw (IO.userError "missing second result binding")
  let some seen := cells.vars.lookup "seen" | throw (IO.userError "missing suffix binding")
  match throwReply, candidate with
  | false, .ok () final =>
    let hostState : Nat × List Bool := final.world.state
    unless hostState.1 == 2 && hostState.2 == [true, true] do
      throw (IO.userError s!"the normal host trace was {reprStr hostState}")
    unless final.cellAt live == some ⟨some (.bool false), true⟩ do
      throw (IO.userError "the second callback did not leave live false")
    unless final.cellAt firstResult == some ⟨some (.bool true), false⟩ &&
        final.cellAt secondResult == some ⟨some (.bool false), false⟩ do
      throw (IO.userError "the two callback results changed order or value")
    unless final.cellAt seen == some ⟨some (.bool false), false⟩ do
      throw (IO.userError "the normal suffix did not observe both callback effects")
  | true, .throw (.str "oracle failed") final =>
    let hostState : Nat × List Bool := final.world.state
    unless hostState.1 == 2 && hostState.2 == [true, true] do
      throw (IO.userError s!"the throwing host trace was {reprStr hostState}")
    unless final.cellAt live == some ⟨some (.bool true), true⟩ do
      throw (IO.userError "the first callback did not remain visible at the second-call throw")
    unless final.cellAt firstResult == some ⟨some (.bool true), false⟩ &&
        final.cellAt secondResult == some ⟨none, false⟩ && final.cellAt seen == some ⟨none, false⟩ do
      throw (IO.userError "the second-call throw lost its first result or ran the suffix")
  | _, _ => throw (IO.userError "the moved graph reached the wrong host-reply completion")

def test : IO Unit := do
  let positive ← parseGraph (sourceText false)
  match positive.apply (moveVar positive) [] with
  | .error why => throw (IO.userError s!"independent undefined var move refused: {why.reason}")
  | .ok moved =>
    checkReply false positive moved
    checkReply true positive moved

  let negative ← parseGraph (sourceText true)
  match negative.apply (moveVar negative) [] with
  | .error why =>
    unless why.reason.contains "cannot exchange units 4 and 5" do
      throw (IO.userError s!"unexpected callback-read refusal: {why.reason}")
  | .ok _ => throw (IO.userError "the checker moved a var read by a reentrant callback")

end EsmSplit.Approaches.Operations

public def main : IO Unit := EsmSplit.Approaches.Operations.test

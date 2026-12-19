module

import Operations.MachineFixedLayout
import Operations.CommonEntry
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def scheduler : World := { World.probe with
  hostRef := fun
    | .binding "queueMicrotask", s => some (.identity "queueMicrotask", s)
    | _, _ => none
  talk := fun
    | .host "queueMicrotask" (.prim .undef) [.handle k] false, s => (.enqueueMicrotask (.handle k), s)
    | .value (.prim .undef), s => (.done (.prim .undef), s)
    | _, s => (.unknown "unexpected scheduling request", s) }

private def linkRows (rows : List (Nat × String)) :=
  AlignedScalarFixture.decode [("main.mjs", rows.map Prod.fst, String.join (rows.map Prod.snd))]

-- Use the actual admitted checkpoint from the fixed-layout checker. The
-- separate export comparison does not project an evaluator result.
private def receipt (ps : List HostPromise) (pair : CheckedProbePair p q) :
    Except String (PLift (MachineFamily.CheckedFor (HostPromise.Worlds ps) p q)) := do
  let r ← CommonValidator.checkFor ps pair
  if exports : exportsMatchFrom pair.before pair.after then
    return ⟨⟨pair.sameExports exports, r.checkpoint⟩⟩
  else throw "changed entry cells"

private def exercise (abrupt : Bool) : IO Unit := do
  let a := (41, "const a = 2;")
  let b := (7, "const b = 3;")
  let tail := [(2,"export let seen = 0;"), (3,"queueMicrotask(() => { seen = a; });"),
    (4,"queueMicrotask(() => { seen = seen * 10 + b; });")] ++ (if abrupt then [(5,"throw 'pending';")] else [])
  let p ← IO.ofExcept (linkRows ([a,b] ++ tail))
  let q ← IO.ofExcept (linkRows ([b,a] ++ tail))
  let pair ← IO.ofExcept (checkProbePair p q)
  let ⟨c⟩ ← IO.ofExcept (receipt [] pair)
  have admitted : HostPromise.Worlds [] scheduler := by simp [HostPromise.Worlds]
  have _stops := c.observations .upToStop
  have _endings := c.observations .endings
  have _same := c.allOutcomes scheduler admitted [] 0
  let some cell := (← IO.ofExcept (EntryExports.resolve "main.mjs" pair.before.linked)).lookup "seen" |
    throw (IO.userError "missing export")
  for prog in [p,q] do
    let .fuel := Machine.runProgram scheduler [] 0 prog | throw (IO.userError "lost exhaustion")
    let .unknown (.unansweredHostRef _) _ := Machine.runProgram World.probe [] 128 prog |
      throw (IO.userError "lost unanswered host read")
    match abrupt, beforeJobs scheduler [] 128 prog, Machine.runProgram scheduler [] 128 prog with
    | true, .throw (.str "pending") s, .throw (.str "pending") t =>
      unless s.jobs.size == 2 && t.jobs == s.jobs && (t.cellAt cell).bind Binding.value == some (.num 0) do
        throw (IO.userError "drained after module threw")
    | false, .ok () s, .ok () t =>
      unless s.jobs.size == 2 && (s.cellAt cell).bind Binding.value == some (.num 0) &&
          t.jobs.isEmpty && (t.cellAt cell).bind Binding.value == some (.num 23) do
        throw (IO.userError "lost FIFO effects")
    | _, _, _ => throw (IO.userError "unexpected machine result")
  if !abrupt then
    match src : Machine.runProgram scheduler [] 128 p with
    | .ok () final =>
      have _normal := c.normalAt admitted src
      pure ()
    | _ => throw (IO.userError "normal source witness missing")

public def main : IO Unit := do
  exercise false
  exercise true
  let a := (41, "const a = Object.defineProperty;")
  let b := (7, "const b = true;")
  let p ← IO.ofExcept (linkRows [a,b])
  let q ← IO.ofExcept (linkRows [b,a])
  let pair ← IO.ofExcept (checkProbePair p q)
  let ⟨c⟩ ← IO.ofExcept (receipt [.ecmascript] pair)
  have _promised := c.allOutcomes
  unless (receipt [] pair).isOk == false do throw (IO.userError "lost admission boundary")

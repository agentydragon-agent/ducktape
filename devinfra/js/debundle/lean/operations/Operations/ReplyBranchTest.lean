module

import Operations.MachineCheckpoint
import Operations.Schedule

public section

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

/-- Both replies follow the same reentrant write. Only the reply controls
whether the suffix reads the imported binding. -/
private def host (reply : Primitive) : World where
  σ := Option Nat
  init := none
  step := fun _ _ _ st => (.unknown "unexpected primitive call", st)
  talk := fun
    | .host "register" _ [.handle k] false, none => (.call (.handle k) (.prim .undef) [], some k)
    | .value (.prim (.num 7)), some k => (.done (.prim reply), some k)
    | _, st => (.unknown "unexpected registration step", st)

private def provider : List (Nat × Stmt) :=
  [(0, .decl .let_ "live" (.bool false)), (1, .decl .const "snapshot" (.var "live")),
   (2, .funDecl (.mk (.fixed "write") .normal false []
     [.expr (.assign (.var "live") (.bool true)), .ret (.num 7)]))]

private def entry : List (Nat × Stmt) :=
  [(3, .decl .const "reply" (.call (.host "register") [.var "write"])),
   (4, .decl .const "result" (.cond (.var "reply") (.var "live") (.bool false)))]

private def source : Program :=
  ⟨"entry", [⟨"entry", [], provider ++ entry, [("result", "result")]⟩]⟩

/-- The mutation changes just one import. The provider's write still
targets its own live cell, and both versions export the same result cell. -/
private def split (binding : String) : Program :=
  ⟨"entry", [
    ⟨"provider", [], provider, [("write", "write"), ("live", "live"), ("snapshot", "snapshot")]⟩,
    ⟨"entry", [⟨"provider", [("write", "write"), (binding, "live")]⟩], entry, [("result", "result")]⟩]⟩

/-- Observe the export immediately before the machine drains jobs. The
callback runs synchronously even when the reply masks its write. -/
private def observe (p : Program) (reply : Primitive) (result : Addr) : IO Bool := do
  let world := host reply
  unless exports world p == some [("result", result)] do
    throw (IO.userError "changed the exported cell")
  let .ok () s := beforeJobs world [] 128 p | throw (IO.userError "registration did not finish")
  unless (show Option Nat from s.world.state) == some 0 do
    throw (IO.userError "registration did not call the writer")
  let some ⟨some (.bool value), false⟩ := s.cellAt result
    | throw (IO.userError "missing conditional result")
  return value

def main : IO Unit := do
  let kept := split "live"
  let changed := split "snapshot"
  let some [("result", result)] := exports World.probe source | throw (IO.userError "missing source export")
  let .ok (.ordered _) := checkMoveSchedule [] source kept
    | throw (IO.userError "refused the original binding")
  for (reply, useLive) in [(Primitive.bool false, false), (.bool true, true), (.str "", false), (.str "read", true)] do
    let before ← observe source reply result
    let moved ← observe kept reply result
    let stale ← observe changed reply result
    unless before == useLive && moved == before && !stale do
      throw (IO.userError "only a falsy reply should mask the stale import")
  let .error refusal := checkMoveSchedule [] source changed
    | throw (IO.userError "accepted the snapshot on the unrecorded branch")
  let expected := LinkedScheduleDifference.scopeBinding 3 4 "live"
  unless refusal.scheduleFailure.bind (·.scheduleDifference) == some expected do
    throw (IO.userError s!"expected a changed capture in the result initializer, got {refusal.reason}")
  if (checkMoveSchedule [] source changed true).isOk then
    throw (IO.userError "exchanges admitted the changed capture")

end

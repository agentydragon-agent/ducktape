module

namespace Debundle.Checker

private initialize traceSchedule : Bool ← do
  return (← IO.getEnv "DEBUNDLE_TRACE_SCHEDULE") == some "1"

/-- Trace the actual evaluation of a pure check, including a failure. A
parent process can timestamp both edges, even if the check never returns. -/
public def scheduleStage {α : Type} (stage : String) (check : Unit → α) : α :=
  if traceSchedule then
    dbgTrace ("debundle-schedule begin " ++ stage) fun _ =>
      let result := check ()
      dbgTrace ("debundle-schedule end " ++ stage) fun _ => result
  else check ()

end Debundle.Checker

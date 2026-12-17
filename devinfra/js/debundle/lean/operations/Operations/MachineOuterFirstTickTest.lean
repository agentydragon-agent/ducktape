module

import Operations.MachineOuterExportReads
import Operations.Schedule

open CoreJS CoreJS.LinkedBehavior CoreJS.LinkedBehavior.JobObservation
open EsmSplit.Approaches.Operations

/-- Ordered links agree on active rows. At one tick the original first row
can still distinguish a throw from exhaustion, even for an export read. -/
public def main : IO Unit := do
  let pause : Nat × Stmt := (0, .expr (.prim (.await .discard) [.var "later"]))
  let idle : Nat × Stmt := (1, .varDecl "visible")
  let init : Nat × Stmt := (2, .decl .const "later" (.num 1))
  let program (body : List (Nat × Stmt)) : Program :=
    ⟨"entry", [⟨"entry", [], body, [("visible", "visible")]⟩]⟩
  let source := program [pause, idle, init]
  let target := program [idle, pause, init]
  let pair ← IO.ofExcept (checkProbePair source target)
  let checked ← IO.ofExcept (checkLinkedMove [] pair)
  have _ordered := checked.orderedLinks
  let cells ← IO.ofExcept (EntryExports.resolve "entry" pair.before.linked)
  let some addr := cells.lookup "visible" | throw (IO.userError "missing export")
  let other ← IO.ofExcept (EntryExports.resolve "entry" pair.after.linked)
  unless other.lookup "visible" == some addr do
    throw (IO.userError "the export changed cells")
  let read := fun {p : Program} (l : CheckedLink p World.probe []) fuel =>
    MachineOuter.readExport l .beforeDrain Machine.call fuel "entry" "visible" addr
  let some (.error _, .ok .undef _) := read pair.before 1
    | throw (IO.userError "lost the export read after the TDZ throw")
  let .fuel := Machine.runProgram World.probe [] 1 target
    | throw (IO.userError "inert declaration did not consume the first tick")
  if (read pair.after 1).isSome || (checked.placement.before? pair 1).isSome then
    throw (IO.userError "transferred a throw across exhaustion")
  let some (.error _, .ok .undef _) := read pair.after 2
    | throw (IO.userError "the second tick did not reach the same TDZ throw")

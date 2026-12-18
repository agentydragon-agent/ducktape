module

public import Operations.ScalarSchedule

public section

namespace EsmSplit.Approaches.Operations.CopyScanWorkload

open CoreJS CoreJS.LinkedBehavior AlignedScalarRows ScheduleFrontier

private def seed : Module :=
  ⟨"seed", [], [(0, .decl .const "s" (.bool true))], [("s","s")]⟩

private def body (i : Nat) : Nat × Stmt :=
  (3*i+7, .decl .var ("x" ++ toString i) (.var "s"))

private def owner (name : String) (is : List Nat) : Module :=
  ⟨name, [⟨"seed",[("s","s")]⟩], is.map body, []⟩

/-- Alternate requested owners, then let the entry traverse all even rows before odd
rows. Occurrence keys come from the installed bodies and are not their dense slots. -/
def programs (n : Nat) : Program × Program :=
  let is := List.range n
  (⟨"entry", [owner "entry" is, seed]⟩,
   ⟨"entry", [⟨"entry", [⟨"even",[]⟩,⟨"odd",[]⟩], [], []⟩,
     owner "even" (is.filter (fun i => i%2 == 0)), owner "odd" (is.filter (fun i => i%2 == 1)), seed]⟩)

/-- Pin the first declaration of x. Reversing its later two writes keeps the
same actual binding in both linked schedules, so the write conflict reaches the scan. -/
def conflict : Program × Program :=
  let m := fun (suffix : List Nat) => (⟨"entry", [⟨"seed",[("s","s")]⟩],
    (7 :: suffix).map (fun i => (i, .decl .var "x" (.var "s"))), []⟩ : Module)
  (⟨"entry", [m [10,13], seed]⟩, ⟨"entry", [m [13,10], seed]⟩)

structure Workload where
  index : ScheduleIndex
  rows : List LinkedUnit

/-- Check full alignment (including the producer) with indexed key coverage.
Only then extract both copy suffixes, retaining the real row lookup for profiling. -/
def prepare (pq : Program × Program) : Except String Workload := do
  let pair ← checkProbePair pq.1 pq.2
  let whole := ScalarSchedule.slots pair
  let ⟨_⟩ ← checkWith pair (C := True) fun _ => do
    let ⟨ok⟩ ← whole.checkKeys
    let cov := ScheduleIndex.coverage ok
    return ⟨⟨trivial, by simpa [whole, ScalarSchedule.slots, ScheduleIndex.ofKeys] using cov.distinct,
      by simpa [whole, ScalarSchedule.slots, ScheduleIndex.ofKeys] using cov.keyPerm⟩⟩
  let 0 :: xs := source pair | throw "source must start with seed"
  let 0 :: ys := target pair | throw "target must start with seed"
  return ⟨ScheduleIndex.ofKeys xs ys, sourceRows pair⟩

/-- Keep linking and alignment outside the repeated scan. Use the same common-row
lookup as the aligned pair, with the already prepared source rows. -/
@[noinline] def scan (w : Workload) (effects : ScheduleIndex → (Nat → LinkedUnit) → Nat → Effect) : Bool :=
  w.index.validate (effects w.index (rowAt w.rows))

end EsmSplit.Approaches.Operations.CopyScanWorkload

end

module

public import Operations.MachineExchange
public import Operations.MachineSchedule
public import EsmSplit.CoreJS.ExchangeScript

@[expose] public section

namespace EsmSplit.Approaches.Operations.SuspendExchange

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink OrderedMachine

variable {p q : Program} {w : World} {d : Display}

/-- Literal swaps apply to arbitrary initial states. Otherwise use the
reached rule just once and transport its result over the shared prefixes. -/
def uniformPrefix (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit)
    (plan : Option (List Nat)) :
    Except String (PLift (MachineFamily.UniformPrefix ready n us vs)) := do
  if let some ⟨direct⟩ := MachineExchange.checkStatic? us vs plan then
    return ⟨fun m _ w d => congrFun (direct w m) (linkState w d ready)⟩
  MachineFamily.uniformFromProbe ready n us vs fun _ =>
    MachineExchange.checkSchedule? us vs n (linkState World.probe [] ready) plan

def checkPrefix (ready : State World.probe) (n : Nat) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Except String (PLift (MachineFamily.EqualPrefix ready n us vs)) := do
  let ⟨same⟩ ← uniformPrefix ready n us vs plan
  return ⟨same n (Nat.le_refl n)⟩

/-- Retain the links for readback. The proof includes the unchanged
suffix and applies at every bound at or above the checked threshold. -/
structure Checked (p q : Program) (n : Nat) where
  pair : CheckedProbePair p q
  before : ∀ m, n ≤ m → ∀ w d, beforeJobs w d (m+8) p = beforeJobs w d (m+8) q

/-- Retain a layout proof at an absolute cutoff. No re-linking or replay
is needed to compare this exchange with an ordered or exchanged layout. -/
theorem Checked.schedule {n : Nat} (c : Checked p q n) : SameScheduleFrom (n+8) p q := by
  intro w d m
  rw [← Nat.add_assoc]
  exact c.before (m+n) (by omega) w d

def checkPair (pair : CheckedProbePair p q) (count n : Nat)
    (plan : Option (List Nat) := ExchangeScript.scriptFor
      ((active pair.before).take count) ((active pair.after).take count)) :
    Except String (Checked p q n) := do
  let ⟨checked⟩ ← MachineFamily.schedule pair count
  let ⟨runs⟩ ← uniformPrefix pair.before.ready n
    ((active pair.before).take count) ((active pair.after).take count) plan
  return ⟨pair, checked.uniform runs⟩

def check (p q : Program) (count n : Nat) : Except String (Checked p q n) := do
  checkPair (← checkProbePair p q) count n

def startup (l : CheckedLink p w d) (fuel : Nat) :=
  Machine.runUnits true fuel (unitsOf l.linked) l.ready

theorem Checked.beforeDrain {n : Nat} (c : Checked p q n) (w : World) (d : Display) :
    startup (c.pair.before.forWorld w d) (n+8) = startup (c.pair.after.forWorld w d) (n+8) := by
  simpa only [startup, beforeJobs, M.bind_apply, (c.pair.before.forWorld w d).equation,
    (c.pair.after.forWorld w d).equation] using c.before n (Nat.le_refl n) w d

/-- The saved activation must be the unique pending reaction and target
the returned promise. The flag distinguishes normal resume from unwinding. -/
def waiting (s : State w) (result promise : Addr) (reject : Bool) : Bool :=
  (s.cellAt result).bind Binding.value == some (.obj promise) &&
  (s.objAt promise).bind Obj.promise == some (.pending []) &&
  match s.jobs.toList with
  | [.reaction kind none (some handler) _] =>
    kind == (if reject then .reject else .fulfill) &&
    match Machine.continuation? handler s with
    | .ok (some (frames, target, rejected)) _ =>
      !frames.isEmpty && target == promise && rejected == reject
    | _ => false
  | _ => false

theorem completes (l : CheckedLink p w d) {fuel : Nat} {paused final : State w}
    (hit : startup l fuel = .ok () paused)
    (done : Machine.drainJobs fuel fuel paused = .ok () final) :
    Machine.runProgram true w d fuel p = .ok () final := by
  unfold startup at hit
  simp only [Machine.runProgram, M.bind_apply, l.equation, hit, done]

end EsmSplit.Approaches.Operations.SuspendExchange

end

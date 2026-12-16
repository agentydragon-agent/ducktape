module

public import Operations.MachineExchange
public import Operations.MachineWritableSwap
public import Operations.OrderedCheck
public import EsmSplit.CoreJS.HostPromise

public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior

/-- The same pre-drain checkpoint gives the same outcome, including pending
jobs on an abrupt exit. No host assumption is needed beyond the schedule's. -/
theorem OrderedMachine.SameScheduleIn.run {worlds : World → Prop} {p q : Program}
    (same : OrderedMachine.SameScheduleIn worlds 0 p q) :
    ∀ w, worlds w → ∀ d n, Machine.runProgram w d n p = Machine.runProgram w d n q :=
  fun w hw d n => MachineCheckpoint.transfer (same w hw d n)

namespace MachinePlacement

/-- Preserve the order tag for delayed scope checking. An unsupported
exchange carries no certificate: another rule can reuse the link comparison
and the same lazy boundary check, including any low-fuel attempt. -/
inductive Attempt (ps : List HostPromise) {p q : Program} (pair : CheckedProbePair p q) (allow : Bool) where
  | ordered (saved : SavedOrder p q)
  | machine (allowed : allow = true) (exports : SameExports p q) (same : SameScheduleFrom 0 p q)
  | admitted (allowed : allow = true) (exports : SameExports p q)
      (same : OrderedMachine.SameScheduleIn (HostPromise.Worlds ps) 0 p q)
  | unsupported (allowed : allow = true) (ready : pair.before.ready = pair.after.ready)
      (boundary : Thunk (Except String (PLift (LinkBoundary pair))))

/-- Only direct spread arguments can enter the iterator rule of
`MachineDenseSpread`. Keep iterator admission separate from the budget
proof; a cost certificate alone cannot justify an absent host promise. -/
private def usesSpread (units : List LinkedUnit) : Bool :=
  units.any fun u => match u.stmt with
    | .decl _ _ (.arr es) | .expr (.arr es) => es.any (fun e => e matches .spreadArg _)
    | _ => false

/-- Compare linked schedules once. Check the original heads at low fuel
before certifying an exchange of active rows at every bound. -/
def check (promises : List HostPromise) {source candidate : Program} (pair : CheckedProbePair source candidate)
    (initial : Option (PLift (pair.before.ready = pair.after.ready)))
    (rows : OrderedMachine.ScheduleRows pair)
    (plan : Thunk (Option (List Nat)))
    (allowInitializerSwap : Bool) :
    Except OrderFailure (Attempt promises pair allowInitializerSwap) := do
  let first := rows.before.units
  let second := rows.after.units
  if swap : allowInitializerSwap = true ∧ !(first.isEqv second fun u v => u.id == v.id) then
    let some ⟨ready⟩ := initial | throw (.link "hoisted link states differ")
    -- Diagnose the exchange before a secondary export mismatch.
    let boundaryCheck := Thunk.mk fun _ => checkLinkBoundary pair rows
    let count := MachineFamily.exchangeCount first second
    -- Host eligibility and the prefix proof use the same displaced rows.
    let left := first.take count
    let checkMachine {worlds : World → Prop} (step : MachinePrefix.Step worlds)
        (ps : List HostPromise) (admit : ∀ w, worlds w → HostPromise.Worlds ps w)
        (finish : SameExports source candidate →
          OrderedMachine.SameScheduleIn worlds 0 source candidate →
          Attempt promises pair allowInitializerSwap) :
        Except OrderFailure (Option (Attempt promises pair allowInitializerSwap)) := do
      let start := pair.before.ready
      -- Try writable cells first. Only the budget fallback splits the
      -- candidate and checks scope agreement on the unchanged suffix.
      let runs? : Option (PLift (∀ w, worlds w → ∀ d n,
          Machine.runUnits (n+2) first (linkState w d start) =
          Machine.runUnits (n+2) second (linkState w d start))) := do
        if let some ⟨runs⟩ := MachineWritableSwap.scheduleIn? ps start first second plan.get then
          return ⟨fun w hw => runs w (admit w hw)⟩
        let right := second.take count
        if usesSpread left || usesSpread right then
          guard (promises.contains .nativeArrayIteration && MachineDenseSpread.closedSpread first &&
            MachineDenseSpread.closedSpread second)
        let ⟨same⟩ ← MachinePrefix.compare? step start left right
        let ⟨tail⟩ ← (MachineExchange.checkOrdered (first.drop count) (second.drop count)).toOption
        return ⟨fun w hw d n => MachineExchange.join (same w hw d n) tail⟩
      let some ⟨runs⟩ := runs? | return none
      let ⟨boundary⟩ ← boundaryCheck.get.mapError OrderFailure.link
      have same : OrderedMachine.SameScheduleIn worlds 2 source candidate := by
        dsimp only [first, second] at runs
        rw [← rows.before.active_eq, ← rows.after.active_eq] at runs
        exact OrderedMachine.SameSchedule.ofActive pair ready boundary.root runs
      let some ⟨all⟩ := OrderedMachine.SameSchedule.allFuelIn? same pair ready boundary.empty rows |
        return none
      return some (finish boundary.exports all)
    -- Choose a single traversal for possible host reads. The prefix
    -- checker resolves the actual callee and checks its host evidence.
    -- The unchanged suffix needs no such evidence.
    let host := left.any fun u =>
      u.stmt matches .decl _ _ (.get (.prim (.globalRef _) []) (.str _)) |
        .decl _ _ (.new (.prim (.globalRef _) []) [.str _]) | .decl _ _ (.call (.var _) [.str _])
    let placed ← if host then
        checkMachine (MachinePrefix.admitted promises) promises (fun _ h => h) (.admitted swap.1)
      else checkMachine MachinePrefix.unitBudget? [] (by simp [HostPromise.Worlds]) fun exports same =>
        .machine swap.1 exports (fun w => same w trivial)
    return placed.getD (.unsupported swap.1 ready boundaryCheck)
  else
    let ⟨order⟩ ← checkOrderedPair pair initial rows
    return .ordered (order.save rows)

end MachinePlacement

end EsmSplit.Approaches.Operations

end

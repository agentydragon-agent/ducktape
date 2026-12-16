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

/-- Retain the proof on success and the first failed exchange otherwise.
The pivot check can explain why a failed exchange cannot be bypassed. -/
inductive Attempt (ps : List HostPromise) {p q : Program} (pair : CheckedProbePair p q) (allow : Bool) where
  | ordered (saved : SavedOrder p q)
  | machine (allowed : allow = true) (exports : SameExports p q) (same : SameScheduleFrom 0 p q)
  | admitted (allowed : allow = true) (exports : SameExports p q)
      (same : OrderedMachine.SameScheduleIn (HostPromise.Worlds ps) 0 p q)
  | unsupported (refusal : ExchangeScript.ExchangeRefusal)

/-- Only direct spread arguments can enter the iterator rule of
`MachineDenseSpread`. Keep iterator admission separate from the budget
proof; a cost certificate alone cannot justify an absent host promise. -/
private def usesSpread (units : List LinkedUnit) : Bool :=
  units.any fun u => match u.stmt with
    | .decl _ _ (.arr es) | .expr (.arr es) => es.any (fun e => e matches .spreadArg _)
    | _ => false

private def usesHost (units : List LinkedUnit) : Bool :=
  units.any fun u =>
    u.stmt matches .decl _ _ (.get (.prim (.globalRef _) []) (.str _)) |
      .decl _ _ (.new (.prim (.globalRef _) []) [.str _]) | .decl _ _ (.call (.var _) [.str _])

/-- The optional refusal inventory asks the same adjacent rule as placement,
under the same promises. A requested swap remains in the diagnostic prefix
even after a refusal. No proof is inferred from the inventory. -/
def diagnoseExchanges (promises : List HostPromise) (ready : State World.probe)
    (first second : List LinkedUnit) (script : List Nat) : Option (Nat × Array (Nat × Nat)) :=
  let ps := if usesHost (first.take (MachineFamily.exchangeCount first second)) then promises else []
  ExchangeScript.diagnoseWith (fun pre a b tail =>
    (MachineWritableSwap.checkIn? ps ready pre a b tail).isSome) first script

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
    let count := MachineFamily.exchangeCount first second
    -- Host eligibility and the prefix proof use the same displaced rows.
    let left := first.take count
    let checkMachine {worlds : World → Prop} (step : MachinePrefix.Step worlds)
        (ps : List HostPromise) (admit : ∀ w, worlds w → HostPromise.Worlds ps w)
        (finish : SameExports source candidate →
          OrderedMachine.SameScheduleIn worlds 0 source candidate →
          Attempt promises pair allowInitializerSwap) :
        Except OrderFailure (Attempt promises pair allowInitializerSwap) := do
      let start := pair.before.ready
      -- Try writable cells first. Only the budget fallback splits the
      -- candidate and checks scope agreement on the unchanged suffix.
      let runs : Except ExchangeScript.ExchangeRefusal (PLift (∀ w, worlds w → ∀ d n,
          Machine.runUnits (n+2) first (linkState w d start) =
          Machine.runUnits (n+2) second (linkState w d start))) := do
        match MachineWritableSwap.scheduleIn ps start first second plan.get with
        | .ok ⟨runs⟩ => return ⟨fun w hw => runs w (admit w hw)⟩
        | .error refusal =>
          let right := second.take count
          if usesSpread left || usesSpread right then
            unless promises.contains .nativeArrayIteration && MachineDenseSpread.closedSpread first &&
                MachineDenseSpread.closedSpread second do throw refusal
          let some ⟨same⟩ := MachinePrefix.compare? step start left right | throw refusal
          let .ok ⟨tail⟩ := MachineExchange.checkOrdered (first.drop count) (second.drop count) | throw refusal
          return ⟨fun w hw d n => MachineExchange.join (same w hw d n) tail⟩
      match runs with
      | .error failure => return .unsupported failure
      | .ok ⟨runs⟩ =>
        let ⟨boundary⟩ ← (checkLinkBoundary pair rows).mapError OrderFailure.link
        have same : OrderedMachine.SameScheduleIn worlds 2 source candidate := by
          dsimp only [first, second] at runs
          rw [← rows.before.active_eq, ← rows.after.active_eq] at runs
          exact OrderedMachine.SameSchedule.ofActive pair ready boundary.root runs
        let some ⟨all⟩ := OrderedMachine.SameSchedule.allFuelIn? same pair ready boundary.empty rows |
          return .unsupported { reason := "cannot compare the first machine step" }
        return finish boundary.exports all
    -- Choose a single traversal for possible host reads. The prefix
    -- checker resolves the actual callee and checks its host evidence.
    -- The unchanged suffix needs no such evidence.
    if usesHost left then
      checkMachine (MachinePrefix.admitted promises) promises (fun _ h => h) (.admitted swap.1)
    else checkMachine MachinePrefix.unitBudget? [] (by simp [HostPromise.Worlds]) fun exports same =>
        .machine swap.1 exports (fun w => same w trivial)
  else
    return .ordered (← checkOrderedPair pair initial rows)

end MachinePlacement

end EsmSplit.Approaches.Operations

end

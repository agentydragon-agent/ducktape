module

public import Operations.CallableCache
public import Operations.ClockContract
public import Operations.SourceReplayWorld
public import EsmSplit.CoreJS.LinkedPivotCheck
public import EsmSplit.CoreJS.StateMatch

public section

namespace EsmSplit.Approaches.Operations.MeasuredSchedule

open CoreJS CoreJS.LinkedBehavior ModuleFiles LiveClosureSource

/-- Use the probe only to compare the actual links. OrderedLinks transports
the initial state and active units to the deployment, including its display. -/
def links (source candidate : Program) :
    Except String (PLift (HoistedFunctionLink.OrderedLinks source candidate)) := do
  let pair ← checkProbePair source candidate
  let some ⟨ready⟩ := StateMatch.probe pair.before.ready pair.after.ready |
    throw "different linked states"
  let a := unitsOf pair.before.linked
  let b := unitsOf pair.after.linked
  let some ⟨same⟩ := sameUnits? (a.filter fun u => !u.stmt.inert) (b.filter fun u => !u.stmt.inert) |
    throw "different active schedules"
  if root : pair.before.ready.region = 0 then
    if empty : a.isEmpty = b.isEmpty then
      if exports : exportsMatchFrom pair.before pair.after = true then
        return ⟨.checked pair ready root empty same (pair.sameExports exports)⟩
      else throw "different export cells"
    else throw "different empty schedules"
  else throw "expected root region"

variable {p : CallableReceiver.Plan} {tree : Readback} {ps : List HostPromise}
    {o : NodeObservations} {t : MeasuredClock.Tape} {fuel : Nat}

/-- Synchronous host records, not an assertion that an external event loop drained. -/
structure Residual where
  frames : Nat
  reactions : Nat
  resolvers : Nat
  callbacks : Nat
  pendingCopy : Bool
  deriving Repr, BEq

def residual (s : ECMAScriptStartup.RealmState) : Residual :=
  ⟨s.pending.length, s.promises.reactions.size, s.promises.resolvers.length,
    s.finalizationRegistries.callbacks.size, s.memory.pendingCopy.isSome⟩

structure Checked (p : CallableReceiver.Plan) (tree : Readback) (ps : List HostPromise)
    (o : NodeObservations) (t : MeasuredClock.Tape) (fuel : Nat) where
  rows : CallablePromotion.Entries
  joined : CallableCache.Joined p tree rows
  ordered : HoistedFunctionLink.OrderedLinks p.initial.installed p.final.layout.installed
  admitted : HostPromise.Worlds ps (ClockContract.world ps o t)
  state : State (ClockContract.world ps o t)
  normal : run (RecursiveSource.call (some (CallableCache.view p tree rows joined)))
    p.final.startupDisplay fuel p.initial.installed = .ok () state
  consumed : t.replay.checkConsumed state.world.state.1.2 = .ok ()
  exactClock : state.world.state.1.2.nowConsumed = t.replay.now.size
  drained : state.world.state.2.remaining = []

def Checked.jobs (c : Checked p tree ps o t fuel) : Residual :=
  residual c.state.world.state.1.1

/-- The two executions have the same whole final state. No decidable
equality on the deployed host, snapshot comparison or second run is needed. -/
theorem Checked.both (c : Checked p tree ps o t fuel) :
    let start := run (W := ClockContract.world ps o t)
      (RecursiveSource.call (some (CallableCache.view p tree c.rows c.joined))) p.final.startupDisplay fuel
    c.rows = InputSliceCheck.projection p ∧
    (GraphRealization.decode p.input p.final tree >>=
      (LinkedInput.installTemplates · p.final.templates)) = .ok p.final.layout.installed ∧
    SameExports p.initial.installed p.final.layout.installed ∧
    HostPromise.Worlds ps (ClockContract.world ps o t) ∧
    start p.initial.installed = .ok () c.state ∧
    start p.final.layout.installed = .ok () c.state ∧
    t.replay.checkConsumed c.state.world.state.1.2 = .ok () ∧
    c.state.world.state.1.2.nowConsumed = t.replay.now.size ∧
    c.state.world.state.2.seen.reverse = ClockContract.bits t ∧
    residual c.state.world.state.1.1 = c.jobs := by
  exact ⟨c.joined.whole.1, c.joined.whole.2, c.ordered.sameExports, c.admitted, c.normal,
    (SourceReplayWorld.ordered _ c.ordered _ _).symm.trans c.normal, c.consumed, c.exactClock,
    by simpa [c.drained] using c.state.world.state.2.ordered, rfl⟩

/-- Deployment observations and the bounded tape are inputs, not inferred
by the checker. The only execution here is in the admitted VM. -/
def check (p : CallableReceiver.Plan) (tree : Readback) (display : Display)
    (ps : List HostPromise) (o : NodeObservations) (t : MeasuredClock.Tape) (fuel : Nat) :
    Except String (Checked p tree ps o t fuel) := do
  unless display == p.final.startupDisplay do throw "wrong startup display"
  let some input := InputSlices.derive? p | throw "invalid source projection"
  let rows := input.entries
  let ⟨joined⟩ ← CallableCache.join p tree input rows
  let ⟨ordered⟩ ← links p.initial.installed p.final.layout.installed
  let ⟨admitted⟩ ← ClockContract.admit ps o t
  let view := CallableCache.view p tree rows joined
  match normal : run (W := ClockContract.world ps o t) (RecursiveSource.call (some view))
      p.final.startupDisplay fuel p.initial.installed with
  | .ok () state =>
    match consumed : t.replay.checkConsumed state.world.state.1.2 with
    | .error why => throw why
    | .ok () =>
      if exactClock : state.world.state.1.2.nowConsumed = t.replay.now.size then
        if drained : state.world.state.2.remaining = [] then
          return ⟨rows, joined, ordered, admitted, state, normal, consumed, exactClock, drained⟩
        else throw "incomplete Date.now reply log"
      else throw "clock count mismatch"
  | .unknown why _ => throw why.message
  | _ => throw "startup did not finish normally"

end EsmSplit.Approaches.Operations.MeasuredSchedule

end

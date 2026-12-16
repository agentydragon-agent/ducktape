module

public import Operations.MachineExchange
public import Operations.MachineWritableSwap
public import Operations.OrderedCheck
public import Operations.OrderedExecution
public import Operations.ScheduleEvidence
public import Operations.StableRead
public import EsmSplit.CoreJS.ExchangeScript
public import EsmSplit.CoreJS.ExactProjectedSwap
public import EsmSplit.CoreJS.HostPromise
public import EsmSplit.CoreJS.HoistedFunctionLink
public import EsmSplit.CoreJS.LinkWorld
public import EsmSplit.CoreJS.LinkedPivotCertificate
public import EsmSplit.CoreJS.LinkedPivotCheck
public import EsmSplit.CoreJS.OrdinaryEnumMove
public import EsmSplit.CoreJS.RunAhead
public import EsmSplit.CoreJS.StateMatch

public section

/-! Compare linked schedules modulo inert declaration rows and an optional
sequence of checked initializer exchanges. The linker does not call the host.
An exchange the exact rule cannot prove falls back to the linked pivot rule,
which runs a local allocating declaration ahead of units isolated from its
region. It preserves normal completions and uncaught throws, and may also
relate effects at a model stop. -/

namespace EsmSplit.Approaches.Operations

open CoreJS
open CoreJS.LinkedBehavior

private theorem runUnits_zero {w : World} (units : List LinkedUnit) (s : State w) :
    runUnits 0 units s = if units.isEmpty then .ok () s else .fuel := by
  cases units with
  | nil => rfl
  | cons u us => obtain ⟨id, stmt, env⟩ := u; rfl

/-- A move retains its strongest proof. Ordered links imply equal runs for
every world, including worlds outside the host promises. -/
inductive MoveProof (promises : List HostPromise) (source candidate : Program) where
  | ordered (saved : SavedOrder source candidate)
  | machine (same : SameScheduleFrom 0 source candidate)
  | admitted (same : OrderedMachine.SameScheduleIn (HostPromise.Worlds promises) 0 source candidate)
  | behavioral (strength : Strength) (holds : strength.Holds (HostPromise.Worlds promises) source candidate)
      (plan : Option (List Nat))
  /-- Initialization precedes any move. This needs neither a successful
  link nor an export check, and determines the machine run by reflexivity. -/
  | unchanged (same : source = candidate)

/-- Both probe links and the decision about their order survive layout
checking and supply the machine transfer directly. -/
structure CheckedSchedule (ps : List HostPromise) (p q : Program) where
  pair : CheckedProbePair p q
  proof : MoveProof ps p q

/-- Specialize only a final layout. The checked pair fixes the linked
scopes for every world and display. A structural order proof alone does
not establish that the machine respects a changed scope. -/
@[expose] def CheckedSchedule.ordered? {ps p q} (schedule : CheckedSchedule ps p q) :
    Option (PLift (OrderedMachine.Evidence p q)) :=
  match schedule.proof with
  | .ordered saved => saved.machine.get.map Prod.fst
  | .machine _ | .admitted _ | .behavioral .. | .unchanged _ => none

variable {ps : List HostPromise} {a b : Program} {allow : Bool}

def MoveProof.strength : MoveProof ps a b → Strength
  | .ordered _ | .machine _ | .admitted _ | .unchanged _ => .allOutcomes
  | .behavioral level .. => level

/-- Keep the statement tied to the semantics that supplied the evidence.
In particular a machine proof covers the whole drain at every fuel. -/
def MoveProof.Guarantee (proof : MoveProof ps a b) : Prop :=
  match proof with
  | .machine _ | .unchanged _ =>
    ∀ w d n, Machine.runProgram w d n a = Machine.runProgram w d n b
  | .admitted _ =>
    ∀ w, HostPromise.Worlds ps w → ∀ d n, Machine.runProgram w d n a = Machine.runProgram w d n b
  | .ordered saved =>
    match saved.allFuel? with
    | some _ => ∀ w d n, Machine.runProgram w d n a = Machine.runProgram w d n b
    | none => proof.strength.Holds (HostPromise.Worlds ps) a b
  | .behavioral .. => proof.strength.Holds (HostPromise.Worlds ps) a b

theorem MoveProof.holds (proof : MoveProof ps a b) : proof.Guarantee := by
  cases proof with
  | ordered saved =>
    simp only [MoveProof.Guarantee, MoveProof.strength]
    cases saved.allFuel? with
    | some all => exact fun w d n => all.down.run w d (Nat.zero_le n)
    | none => exact fun w _ => saved.links.equalRuns w
  | machine same => exact fun w d n => same.run w d (Nat.zero_le n)
  | admitted same => exact fun w hw d n => MachineCheckpoint.transfer (same w hw d n)
  | behavioral _ holds _ => exact holds
  | unchanged same => subst b; exact fun _ _ _ => rfl

/-- Only a check that permits exchanges can return a weaker schedule result.
Both arms certify the entry's live export cells. -/
inductive Checked (promises : List HostPromise) (source candidate : Program) (allowInitializerSwap : Bool) where
  | ordered (saved : SavedOrder source candidate)
  | machine (allowed : allowInitializerSwap = true) (exports : SameExports source candidate)
      (same : SameScheduleFrom 0 source candidate)
  | admitted (allowed : allowInitializerSwap = true) (exports : SameExports source candidate)
      (same : OrderedMachine.SameScheduleIn (HostPromise.Worlds promises) 0 source candidate)
  | exchanged (allowed : allowInitializerSwap = true) (result : ScheduleResult promises source candidate)
      (allOutcomesFailure : Option (Thunk AllOutcomesFailure))
      (plan : Option (List Nat))

def Checked.proof : Checked ps a b allow → MoveProof ps a b
  | .ordered links => .ordered links
  | .machine _ _ same => .machine same
  | .admitted _ _ same => .admitted same
  | .exchanged _ result _ plan => .behavioral result.strength result.holds plan

theorem Checked.ordered_strength (links : SavedOrder a b) :
    (Checked.ordered links : Checked ps a b allow).proof.strength = .allOutcomes := by
  simp [Checked.proof, MoveProof.strength]

def Checked.allOutcomesFailure : Checked ps a b allow → Option (Thunk AllOutcomesFailure)
  | .ordered _ | .machine .. | .admitted .. => none
  | .exchanged _ _ failure _ => failure

theorem Checked.exports (checked : Checked ps a b allow) : SameExports a b := by
  cases checked with
  | ordered saved => exact saved.links.sameExports
  | machine _ exports _ | admitted _ exports _ => exact exports
  | exchanged _ result _ _ => exact result.exports

theorem Checked.orderedLinks (checked : Checked ps a b false) : HoistedFunctionLink.OrderedLinks a b := by
  cases checked with
  | ordered saved => exact saved.links
  | exchanged allowed | machine allowed | admitted allowed => contradiction

/-- Only direct spread arguments can enter the iterator rule of
`MachineDenseSpread`. Keep iterator admission separate from the budget
proof; a cost certificate alone cannot justify an absent host promise. -/
private def usesSpread (units : List LinkedUnit) : Bool :=
  units.any fun u => match u.stmt with
    | .decl _ _ (.arr es) | .expr (.arr es) => es.any (fun e => e matches .spreadArg _)
    | _ => false

/-- A literal swap can rely on preserved writable cells. Otherwise prove
equal costs and snapshots up to the last displacement. The untouched
suffix need only match in scope and captures, even if it suspends. -/
private def machineRuns? {worlds : World → Prop} (step : MachinePrefix.Step worlds)
    (ps : List HostPromise) (admit : ∀ w, worlds w → HostPromise.Worlds ps w)
    (promises : List HostPromise) (initial : State World.probe)
    (first second : List LinkedUnit) (plan : Option (List Nat)) (count : Nat) :
    Option (PLift (∀ w, worlds w → ∀ d n, Machine.runUnits (n+2) first (linkState w d initial) =
      Machine.runUnits (n+2) second (linkState w d initial))) := do
  if let some ⟨runs⟩ := MachineWritableSwap.scheduleIn? ps initial first second plan then
    return ⟨fun w hw => runs w (admit w hw)⟩
  let left := first.take count
  let right := second.take count
  if usesSpread left || usesSpread right then
    guard (promises.contains .nativeArrayIteration && MachineDenseSpread.closedSpread first &&
      MachineDenseSpread.closedSpread second)
  let ⟨same⟩ ← MachinePrefix.compare? step initial left right
  let ⟨tail⟩ ← (MachineExchange.checkOrdered (first.drop count) (second.drop count)).toOption
  return ⟨fun w hw d n => MachineExchange.join (same w hw d n) tail⟩

/-- Check that both actual links start with the same captured hoisted
functions and export cells. Once those are installed, only the non-inert
schedule needs to be compared. The initializer rule checks every adjacent
exchange against the actual linked prefix. -/
private def checkExactMove (promises : List HostPromise) {source candidate : Program} (pair : CheckedProbePair source candidate)
    (initial : Option (PLift (pair.before.ready = pair.after.ready)))
    (rows : OrderedMachine.ScheduleRows pair)
    (plan : Thunk (Option (List Nat)))
    (allowInitializerSwap : Bool) :
    Except ExactProjectedSwap.ExchangeRefusal (Checked promises source candidate allowInitializerSwap) := do
  let first := rows.before.units
  let second := rows.after.units
  if swap : allowInitializerSwap = true ∧ !(first.isEqv second fun u v => u.id == v.id) then
    let some ⟨ready⟩ := initial |
      throw ({ reason := "hoisted link states differ" } : ExactProjectedSwap.ExchangeRefusal)
    -- Diagnose the exchange before a secondary export mismatch. Force
    -- the shared boundary check only after a successful replay.
    let boundaryCheck := Thunk.mk fun _ => (checkLinkBoundary pair rows).mapError fun reason =>
      ({ reason } : ExactProjectedSwap.ExchangeRefusal)
    let count := MachineFamily.exchangeCount first second
    let checkMachine {worlds : World → Prop} (step : MachinePrefix.Step worlds)
        (ps : List HostPromise) (admit : ∀ w, worlds w → HostPromise.Worlds ps w)
        (finish : SameExports source candidate →
          OrderedMachine.SameScheduleIn worlds 0 source candidate →
          Checked promises source candidate allowInitializerSwap) :
        Except ExactProjectedSwap.ExchangeRefusal
          (Option (Checked promises source candidate allowInitializerSwap)) := do
      let some ⟨runs⟩ := machineRuns? step ps admit promises pair.before.ready first second plan.get count |
        return none
      let ⟨boundary⟩ ← boundaryCheck.get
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
    let host := (first.take count).any fun u =>
      u.stmt matches .decl _ _ (.get (.prim (.globalRef _) []) (.str _)) |
        .decl _ _ (.new (.prim (.globalRef _) []) [.str _]) | .decl _ _ (.call (.var _) [.str _])
    let placed ← if host then
        checkMachine (MachinePrefix.admitted promises) promises (fun _ h => h) (.admitted swap.1)
      else checkMachine MachinePrefix.unitBudget? [] (by simp [HostPromise.Worlds]) fun exports same =>
        .machine swap.1 exports (fun w => same w trivial)
    if let some checked := placed then return checked
    let ⟨runs⟩ ← StableRead.check promises pair.before.ready first second plan.get
    let ⟨boundary⟩ ← boundaryCheck.get
    return .exchanged swap.1 ⟨.allOutcomes, boundary.exports, by
      intro w hw display fuel
      let before := pair.before.forWorld w display
      let after := pair.after.forWorld w display
      have readyFor : before.ready = after.ready := congrArg (linkState w display) ready
      have rootFor : before.ready.region = 0 := boundary.root
      rw [run_after_link fuel before, run_after_link fuel after, ← readyFor]
      let a := unitsOf pair.before.linked
      let b := unitsOf pair.after.linked
      change runUnits fuel a before.ready = runUnits fuel b before.ready
      cases fuel with
      | zero => rw [runUnits_zero, runUnits_zero, boundary.empty]
      | succ fuel =>
        rw [HoistedFunctionLink.runUnits_filter_inert fuel a before.ready rootFor,
          HoistedFunctionLink.runUnits_filter_inert fuel b before.ready rootFor]
        dsimp only [first, second] at runs
        rw [← rows.before.active_eq, ← rows.after.active_eq] at runs
        exact runs w hw display (fuel + 1)⟩ none plan.get
  else
    let ⟨order⟩ ← (checkOrderedPair pair initial rows).mapError fun failure =>
      -- A pivot fallback diagnoses its own final comparison.
      let difference := match failure with
        | .units => if allowInitializerSwap then none else firstLinkedScheduleDifference first second
        | .link _ => none
      let reason := failure.reason
      ({ reason := (difference.map fun d => s!"{reason} ({d.reason})").getD reason
         scheduleDifference := difference } : ExactProjectedSwap.ExchangeRefusal)
    return .ordered (order.save rows)

/-- The retained-request attempt has its own linked positions. Keep these
separate from the first failure used for request attribution and recovery. -/
structure RetainedFailure where
  reason : String
  scheduleFailure : Option ScheduleFailure
  implicated : Option (List Nat) := none
  planning : Bool := false
  importList : Bool := false

/-- A schedule refusal preserves the checker's diagnostic evidence for the CLI. -/
structure MoveRefusal where
  reason : String
  units : List Nat := []
  scheduleFailure : Option ScheduleFailure := none
  retainedFailure : Option RetainedFailure := none

def MoveRefusal.ofReason (reason : String) : MoveRefusal := { reason }

/-- The first advancing unit and the first outstanding source unit it crosses
for which neither is a possible pivot (`runsAhead`). The pivot
proof can also move all crossed units in the reverse direction. This filter
only nominates pivots. The linked checker verifies their frames and completions. -/
private def throwingAdvance? (promises : List HostPromise) (source candidate : List LinkedUnit) :
    Option (Nat × Option Nat) := Id.run do
  let position : Std.HashMap Nat Nat := source.zipIdx.foldl (fun m (u, i) => m.insert u.id i) {}
  let units := source.toArray
  let mut seen : Std.HashSet Nat := {}
  -- Every source unit before `done` has already run in the candidate.
  let mut done := 0
  -- Below this cursor, every outstanding source unit is a possible reverse
  -- pivot. Extend the checked prefix only when a forward pivot fails.
  let mut reverse := 0
  for u in candidate do
    let i := position.getD u.id 0
    if done < i && !runsAhead promises u then
      reverse := max reverse done
      while reverse < i do
        let earlier := units[reverse]?
        unless seen.contains reverse || earlier.any (runsAhead promises) do
          return some (u.id, earlier.map (·.id))
        reverse := reverse + 1
    seen := seen.insert i
    while seen.contains done do
      done := done + 1
  return none

/-- A declaration that captures the writable method via the stable-read rule.
Match linked syntax, where a shadowed Object is a lexical read, not a globalRef. -/
private def capturesDefiner : CoreJS.Stmt → Bool
  | .decl _ _ (.get (.prim (.globalRef name) []) (.str key)) =>
    let method := StableIntrinsic.objectDefineProperty
    name == method.binding.name && key == (method.property.key : JSString)
  | _ => false

/-- An inert unit, literal initializer or closure creation cannot replace a
realm method or invoke a setter. Do not extend this to arbitrary computed
keys or property reads: their coercions and getters can run supplied code. -/
private def transparentToCapture (stmt : CoreJS.Stmt) : Bool :=
  stmt.inert || match stmt with
    | .decl _ _ e => e.isLiteral || (e matches .func _)
    | _ => false

/-- Record the preceding capture for each potentially effectful unit, including
captures themselves. An exchange inside one interval is left to the normal
checker. Crossing a capture in either direction changes at least one pair. -/
private def captureIntervals (units : List LinkedUnit) : List (Nat × Option Nat) := Id.run do
  let mut previous := none
  let mut result := []
  for u in units do
    unless transparentToCapture u.stmt do
      result := (u.id, previous) :: result
      if capturesDefiner u.stmt then previous := some u.id
  return result

private def captureConflict? (source candidate : List LinkedUnit) : Option Nat := Id.run do
  unless source.any (fun u => capturesDefiner u.stmt) do return none
  let intervals := Std.HashMap.ofList (captureIntervals source)
  for (id, previous) in captureIntervals candidate do
    unless intervals[id]? == some previous do
      return some id
  return none

/-- Prove the move by exact adjacent exchanges when possible. Otherwise run
allocation-only declarations ahead of crossed units by the linked pivot rule:
each moved initializer writes only its own region, the linked heap holds no
pointer into that region, and no crossed unit captures a cell there. So a
crossed unit cannot read the declared binding (TDZ), observe its objects, or
call code that does. A binding the initializer reads in another region gets
the same protection, except from that region's own local declaration, so no
crossed unit writes it. A refusal lists the linked unit ids it names.

The result holds in every world that satisfies `promises`
(`HostPromise.Worlds`); with none, in every world. Exact exchange can project
a stable intrinsic read to its value at the same fuel cost. The pivot rule
can use the same read to prove an initializer completes without effects.
Exact exchanges give equal runs (`.allOutcomes`); the
pivot rule gives equal endings and equal effects up to a stop (`.upToStop`),
or equal endings only (`.endings`) when the schedule rotates a local group. -/
private def checkUnder (promises : List HostPromise) {source candidate : Program}
    (pair : CheckedProbePair source candidate) (rows : OrderedMachine.ScheduleRows pair)
    (allowInitializerSwap := false)
    (incoming : Thunk (Option (IncomingRegions pair.before.ready)) :=
      Thunk.mk fun _ => IncomingRegions.prepare? pair.before.ready) :
    Except MoveRefusal (Checked promises source candidate allowInitializerSwap) := do
  let before := rows.before.full
  let after := rows.after.full
  -- Both checks compare the two linked heaps, whose closures carry their whole
  -- function bodies: compare them once.
  let initial := Thunk.mk fun _ => StateMatch.probe pair.before.ready pair.after.ready
  -- Do not plan exchanges for ordered moves. The exact proof, any
  -- diagnostic and the machine all use the same active-unit positions.
  let first := rows.before.units
  let second := rows.after.units
  let plan := Thunk.mk fun _ => ExchangeScript.scriptFor first second
  match checkExactMove promises pair initial.get rows plan allowInitializerSwap with
  | .ok checked => return checked
  | .error refusal => do
    let exact := refusal.reason
    -- Names the units in each refusal's schedules (a diagnostic suffix only).
    let located (ids : List Nat) (why obligation exactExchange : String)
        (obligationCode : Option StructuralRefusalCode := none)
        (regionWitness : Option RegionWitness := none)
        (scheduleDifference : Option LinkedScheduleDifference := none)
        (crossed : Option Nat := none) : MoveRefusal :=
      -- Locate the crossed unit without attributing the refusal to its operation.
      let (reason, failure) := explainScheduleFailure source candidate before after (ids ++ crossed.toList)
        why obligation exactExchange obligationCode regionWitness scheduleDifference
      { reason, units := ids.eraseDups, scheduleFailure := some failure }
    let .isTrue allowed := (inferInstance : Decidable (allowInitializerSwap = true)) |
      throw (located refusal.units exact exact exact (scheduleDifference := refusal.scheduleDifference))
    if let some (id, crossed) := throwingAdvance? promises before after then
      let missing := ((before.find? (·.id == id)).bind fun u =>
        (OrdinaryEnum.site? u).map fun ⟨site, _⟩ => site.missingPromises promises).getD []
      let obligation := s!"unit {id} may throw ahead of units it follows in the source" ++
        (crossed.map fun earlier => s!", including unit {earlier}").getD ""
      throw (located (refusal.units ++ [id]) s!"{exact}; {obligation}" obligation exact
        (some (.initializerMayThrowAhead id (missing.map HostPromise.id))) (crossed := crossed))
    match checkLinkedSchedules promises pair.before pair.after {} (incoming := incoming)
        (initial := initial) with
    | .ok ⟨strength, exports, holds⟩ =>
      let allOutcomesFailure : Option (Thunk AllOutcomesFailure) := match strength with
        | .allOutcomes => none
        | .upToStop | .endings => some (Thunk.mk fun _ =>
          let locate := locateScheduleUnit source candidate before after
          { reason := exact
            namedUnits := refusal.units.eraseDups.map locate
            exchangeInventory := Thunk.mk fun _ => do
              guard (!refusal.units.isEmpty)
              let (checked, refusals) ← ExactProjectedSwap.diagnoseExchanges pair.before.ready
                first (← plan.get)
              let ids := refusals.toList.flatMap fun (earlier, later) => [earlier, later]
              return { checked, refusals, units := ids.eraseDups.map locate } })
      return .exchanged allowed ⟨strength, exports, holds⟩ allOutcomesFailure plan.get
    | .error pivot => throw (located refusal.units s!"{exact}; {pivot.reason}" pivot.reason exact
        (StructuralRefusal.reasonCode pivot) (StructuralRefusal.regionWitness? pivot)
        (StructuralRefusal.linkedScheduleDifference? pivot))

/-- A capture crossing a possible write cannot use the startup identity as
evidence. Other proofs of the same schedules remain available, e.g. when the
crossed unit only initializes a fresh object. Keep independent deployment
contracts (such as absence of an own prototype key). -/
def checkMoveNaming (promises : List HostPromise) {source candidate : Program}
    (pair : CheckedProbePair source candidate) (allowInitializerSwap := false)
    (incoming : Thunk (Option (IncomingRegions pair.before.ready)) :=
      Thunk.mk fun _ => IncomingRegions.prepare? pair.before.ready) :
    Except MoveRefusal (Checked promises source candidate allowInitializerSwap) := do
  let rows := OrderedMachine.scheduleRows pair
  let some id := captureConflict? rows.before.full rows.after.full |
    return ← checkUnder promises pair rows allowInitializerSwap incoming
  let keep := fun (p : HostPromise) => !(p matches .observations .. | .intrinsic .. | .unreplacedBinding ..)
  let checked ← (checkUnder (promises.filter keep) pair rows allowInitializerSwap incoming).mapError fun refusal =>
    { refusal with reason := s!"cannot justify the Object.defineProperty capture across unit {id} without stable host reads: {refusal.reason}" }
  match checked with
  | .ordered links => return .ordered links
  | .machine allowed exports same => return .machine allowed exports same
  | .admitted allowed exports same =>
    return .admitted allowed exports fun w hw => same w (fun p hp => hw p (List.mem_filter.mp hp).1)
  | .exchanged allowed result failure plan =>
    return .exchanged allowed ⟨result.strength, result.exports,
      result.holds.mono (fun _ hw p hp => hw p (List.mem_filter.mp hp).1)⟩ failure plan

def checkLinkedMove (promises : List HostPromise) {source candidate : Program}
    (pair : CheckedProbePair source candidate) (allowInitializerSwap := false) :
    Except String (Checked promises source candidate allowInitializerSwap) :=
  (checkMoveNaming promises pair allowInitializerSwap).mapError (·.reason)

def checkMoveSchedule (promises : List HostPromise) (source candidate : Program)
    (allowInitializerSwap := false) :
    Except MoveRefusal (Checked promises source candidate allowInitializerSwap) := do
  let pair ← (checkProbePair source candidate).mapError MoveRefusal.ofReason
  checkMoveNaming promises pair allowInitializerSwap

/-- Success without exchanges certifies the two input programs themselves,
without a reference execution or any host premise. -/
theorem checkMoveSchedule_ordered (promises : List HostPromise) (source candidate : Program)
    (accepted : (checkMoveSchedule promises source candidate).isOk = true) :
    HoistedFunctionLink.OrderedLinks source candidate := by
  cases h : checkMoveSchedule promises source candidate with
  | ok checked => exact checked.orderedLinks
  | error reason => simp [h, Except.isOk, Except.toBool] at accepted

end EsmSplit.Approaches.Operations

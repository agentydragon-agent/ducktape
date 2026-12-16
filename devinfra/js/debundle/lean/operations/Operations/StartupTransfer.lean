module

public import Operations.GraphRealization
public import Operations.MachineFamily
public import Operations.OrderedMachine
public import EsmSplit.CoreJS.ExchangeScript

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior OrderedMachine

variable {w : World} {p q : Program} {d : Display} {ps : List HostPromise}

/-- A reached-state script can mix literal, alias and constant-call exchanges.
Check the links in the probe world, then establish each conditional pair at
the end of its current prefix in the selected world and display. -/
def reachedFrom (pair : CheckedProbePair p q) (l : CheckedLink p w d) (r : CheckedLink q w d)
    (n : Nat) (plan : Option (List Nat)) (contract : MachineProjection.Contract w := .empty) :
    Option (PLift (Machine.runUnits true (n+8) (unitsOf l.linked) l.ready =
      Machine.runUnits true (n+8) (unitsOf r.linked) r.ready)) := do
  let ⟨readySame⟩ ← StateMatch.probe pair.before.ready pair.after.ready
  let .isTrue root := (inferInstance : Decidable (pair.before.ready.region = 0)) | none
  let us := active pair.before
  let vs := active pair.after
  let initial := linkState w d pair.before.ready
  let ⟨runs⟩ ← MachineExchange.checkSchedule? us vs n initial plan contract
  have rootBefore : initial.region = 0 := root
  return ⟨by
    rw [unique l (pair.before.forWorld w d), unique r (pair.after.forWorld w d)]
    simp only [CheckedLink.forWorld, ← readySame]
    rw [filter_inert (n+6) (unitsOf pair.before.linked) initial rootBefore,
      filter_inert (n+6) (unitsOf pair.after.linked) initial rootBefore]
    exact runs⟩

/-- Prove equality at the pre-drain checkpoint in an admitted world.
An ordered move needs a scope proof. An exchange needs a checked script,
either for all worlds or at the states reached in this world and display. -/
def transferUnits (hw : HostPromise.Worlds ps w) (l : CheckedLink p w d)
    (r : CheckedLink q w d) (n : Nat) (layout : Option (CheckedSchedule ps p q) := none) :
    Except String (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q)) := do
  let ordered (schedule : CheckedSchedule ps p q) :=
    match schedule.ordered? with
    | none => Except.error "unsupported ordered machine scope"
    | some ⟨ev⟩ => .ok (PLift.up (ev.schedule schedule.pair w d (n+6)))
  if let some schedule := layout then
    if let .unchanged same := schedule.proof then
      return ⟨congrArg (beforeJobs w d (n+8)) same⟩
    if schedule.proof matches .ordered _ then return ← ordered schedule
  let pair ← match layout with
    | some checked => pure checked.pair
    | none => checkProbePair p q
  let count := MachineFamily.exchangeCount (active pair.before) (active pair.after)
  if count == 0 then
    -- A standalone transfer can have a bare pair without an ordered witness.
    let checked ← checkLinkedMove ps pair
    ordered ⟨pair, checked.proof⟩
  else
    let plan := match layout with
      | some ⟨_, .behavioral _ _ plan⟩ => plan
      | _ => ExchangeScript.scriptFor (active pair.before) (active pair.after)
    if let .ok ⟨checked⟩ := MachineFamily.schedule pair count then
      if let .ok ⟨prefixRuns⟩ := SuspendExchange.checkPrefix pair.before.ready n
          ((active pair.before).take count) ((active pair.after).take count) plan then
        return ⟨checked.before prefixRuns w d⟩
    let some ⟨same⟩ := reachedFrom pair l r n plan (.admitted hw) | throw "unsupported machine exchange"
    return ⟨by simp only [beforeJobs, M.bind_apply, l.equation, r.equation, same]⟩

/-- For ordered layouts the scope check decides transfer independently
of the reference world and startup bound. -/
theorem transferUnits_ordered (hw : HostPromise.Worlds ps w) (pair : CheckedProbePair p q)
    (links : HoistedFunctionLink.OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat) :
    (transferUnits hw l r n (some ⟨pair, .ordered links⟩)).isOk =
      (CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩).isSome := by
  cases hit : CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩ <;>
    simp only [transferUnits, hit, ↓reduceIte] <;> rfl

/-- Equality extends through the same job drain. Normal completion still
requires a separate witness from the reference execution. -/
def checkMachineTransfer (hw : HostPromise.Worlds ps w) (l : CheckedLink p w d)
    (r : CheckedLink q w d) (n : Nat) (layout : Option (CheckedSchedule ps p q) := none) :
    Except String (PLift (Machine.runProgram true w d (n+8) p = Machine.runProgram true w d (n+8) q)) := do
  let ⟨same⟩ ← (transferUnits hw l r n layout).mapError ("cannot transfer startup: " ++ ·)
  return ⟨MachineCheckpoint.transfer same⟩

def transferSchedule (hw : HostPromise.Worlds ps w) (l : CheckedLink p w d)
    (r : CheckedLink q w d) (n : Nat) :
    Option (PLift (Machine.runProgram true w d (n+8) p = Machine.runProgram true w d (n+8) q)) :=
  (checkMachineTransfer hw l r n).toOption

/-- Preserve the universal machine proof on an ordered layout, independently
of the particular reference world that witnesses normal completion. -/
structure CertifiedStartup (proof : MoveProof ps p q) (display : Display) : Prop where
  matched : MatchedStartup ps p q display
  ordered : (proof matches .ordered _) = true → SameSchedule p q
  exactLevel : proof.strength = .allOutcomes

/-- Recover the evidence from the very decision that transferred the checkpoint.
No further scope check or execution is needed. -/
theorem ordered_of_transfer (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat)
    (hit : (transferUnits hw l r n (some layout)).isOk = true)
    (ordered : (layout.proof matches .ordered _) = true) : SameSchedule p q := by
  obtain ⟨pair, links | _ | _⟩ := layout
  · rw [transferUnits_ordered] at hit
    obtain ⟨⟨evidence⟩, _⟩ := Option.isSome_iff_exists.mp hit
    exact evidence.schedule pair
  · contradiction
  · contradiction

/-- Transfer the completed reference run to the actual installed candidate.
Equality through the drain alone would also relate matching stops. -/
def checkStartup
    (completed : StartupCompletes ps p d w referenceFuel)
    (layout : CheckedSchedule ps p q)
    (exactLevel : layout.proof.strength = .allOutcomes) :
    Except String (PLift (CertifiedStartup layout.proof d)) := do
  let l := layout.pair.before.forWorld w d
  let r := layout.pair.after.forWorld w d
  match hit : transferUnits completed.1 l r (referenceFuel - 8) (some layout) with
  | .error why => throw ("cannot transfer startup: " ++ why)
  | .ok ⟨same⟩ =>
    return ⟨completed.transfer (MachineCheckpoint.transfer same),
      ordered_of_transfer completed.1 layout l r (referenceFuel - 8) (by rw [hit]; rfl), exactLevel⟩

/-- Check the graph's saved links and schedule in the supplied admitted world,
including the jobs scheduled by the reference run. -/
def checkWorldStartup (state : GraphState) (exactLevel : state.layout.strength = .allOutcomes)
    (hw : HostPromise.Worlds state.promises w) :
    Except String (PLift (MatchedStartup state.promises state.installed state.layout.installed
      state.startupDisplay)) := do
  let layout : CheckedSchedule state.promises state.installed state.layout.installed :=
    ⟨⟨(← state.originalLink).link, ← state.layout.link⟩, state.layout.proof⟩
  match hit : Machine.runProgram true w state.startupDisplay referenceFuel state.installed with
  | .ok () final =>
    let ⟨checked⟩ ← checkStartup (w := w) (d := state.startupDisplay) ⟨hw, final, hit⟩ layout exactLevel
    return ⟨checked.matched⟩
  | _ => throw "machine startup did not complete normally"

end EsmSplit.Approaches.Operations

end

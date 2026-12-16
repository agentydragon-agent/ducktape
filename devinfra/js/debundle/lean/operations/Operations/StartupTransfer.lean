module

public import Operations.MachineFamily
public import Operations.OrderedCheck

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior OrderedMachine

variable {w : World} {p q : Program} {d : Display} {ps : List HostPromise}

/-- A reached-state script can mix literal, alias and constant-call exchanges.
Check the links in the probe world, then establish each conditional pair at
the end of its current prefix in the selected world and display. -/
def reachedFrom (pair : CheckedProbePair p q) (d : Display) (n : Nat)
    (plan : Option (List Nat)) (contract : MachineProjection.Contract w) :
    Option (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q)) := do
  let ⟨readySame⟩ ← StateMatch.probe pair.before.ready pair.after.ready
  let .isTrue root := (inferInstance : Decidable (pair.before.ready.region = 0)) | none
  let initial := linkState w d pair.before.ready
  let ⟨runs⟩ ← MachineExchange.checkSchedule? (active pair.before) (active pair.after) n initial plan contract
  have rootBefore : initial.region = 0 := root
  return ⟨by
    simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d,
      link_from_probe pair.after w d, ← readySame]
    rw [filter_inert (n+6) (unitsOf pair.before.linked) initial rootBefore,
      filter_inert (n+6) (unitsOf pair.after.linked) initial rootBefore]
    exact runs⟩

/-- Use the saved links and placement decision. Only a displaced schedule
needs a script, and only the recorded proposal may justify that exchange. -/
def transferUnits (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (d : Display) (n : Nat) :
    Except String (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q)) := do
  let ordered (schedule : CheckedSchedule ps p q) :=
    match schedule.ordered? with
    | none => Except.error "unsupported ordered machine scope"
    | some ⟨ev⟩ => .ok (PLift.up (ev.schedule schedule.pair w d (n+6)))
  match layout.proof with
  | .unchanged same => return ⟨congrArg (beforeJobs w d (n+8)) same⟩
  | .ordered _ => ordered layout
  | .behavioral _ _ plan =>
    let pair := layout.pair
    let us := active pair.before
    let vs := active pair.after
    let count := MachineFamily.exchangeCount us vs
    if count == 0 then
      let ⟨links⟩ ← (checkOrderedLinks pair).mapError (·.reason)
      return ← ordered ⟨pair, .ordered links⟩
    if let .ok ⟨checked⟩ := MachineFamily.schedule pair count then
      if let .ok ⟨prefixRuns⟩ := SuspendExchange.checkPrefix pair.before.ready n
          (us.take count) (vs.take count) plan then
        return ⟨checked.before prefixRuns w d⟩
    let some result := reachedFrom pair d n plan (.admitted hw) | throw "unsupported machine exchange"
    return result

/-- For ordered layouts the scope check decides transfer independently
of the reference world and startup bound. -/
theorem transferUnits_ordered (hw : HostPromise.Worlds ps w) (pair : CheckedProbePair p q)
    (links : HoistedFunctionLink.OrderedLinks p q)
    (d : Display) (n : Nat) :
    (transferUnits hw ⟨pair, .ordered links⟩ d n).isOk =
      (CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩).isSome := by
  cases hit : CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩ <;>
    simp only [transferUnits, hit] <;> rfl

/-- Equality extends through the same job drain. Normal completion still
requires a separate witness from the reference execution. -/
def checkMachineTransfer (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (d : Display) (n : Nat) :
    Except String (PLift (Machine.runProgram true w d (n+8) p = Machine.runProgram true w d (n+8) q)) := do
  let ⟨same⟩ ← (transferUnits hw layout d n).mapError ("cannot transfer startup: " ++ ·)
  return ⟨MachineCheckpoint.transfer same⟩

/-- Preserve the universal machine proof on an ordered layout, independently
of the particular reference world that witnesses normal completion. -/
structure CertifiedStartup (proof : MoveProof ps p q) (display : Display) : Prop where
  matched : MatchedStartup ps p q display
  ordered : (proof matches .ordered _) = true → SameSchedule p q
  exactLevel : proof.strength = .allOutcomes

/-- Recover the evidence from the very decision that transferred the checkpoint.
No further scope check or execution is needed. -/
theorem ordered_of_transfer (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (d : Display) (n : Nat)
    (hit : (transferUnits hw layout d n).isOk = true)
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
  match hit : transferUnits completed.1 layout d (referenceFuel - 8) with
  | .error why => throw ("cannot transfer startup: " ++ why)
  | .ok ⟨same⟩ =>
    return ⟨completed.transfer (MachineCheckpoint.transfer same),
      ordered_of_transfer completed.1 layout d (referenceFuel - 8) (by rw [hit]; rfl), exactLevel⟩

/-- Recover the saved links of the original and installed programs without relinking. -/
def GraphState.savedLinks (state : GraphState) :
    Except String (CheckedProbePair state.installed state.layout.installed) := do
  return ⟨(← state.originalLink).link, ← state.layout.link⟩

/-- Check the graph's saved links and schedule in the supplied admitted world,
including the jobs scheduled by the reference run. -/
def checkWorldStartup (state : GraphState) (exactLevel : state.layout.strength = .allOutcomes)
    (hw : HostPromise.Worlds state.promises w) :
    Except String (PLift (MatchedStartup state.promises state.installed state.layout.installed
      state.startupDisplay)) := do
  let layout : CheckedSchedule state.promises state.installed state.layout.installed :=
    ⟨← state.savedLinks, state.layout.proof⟩
  match hit : Machine.runProgram true w state.startupDisplay referenceFuel state.installed with
  | .ok () final =>
    let ⟨checked⟩ ← checkStartup (w := w) (d := state.startupDisplay) ⟨hw, final, hit⟩ layout exactLevel
    return ⟨checked.matched⟩
  | _ => throw "machine startup did not complete normally"

end EsmSplit.Approaches.Operations

end

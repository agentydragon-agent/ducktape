module

public import Operations.GraphRealization
public import Operations.MachineFamily
public import Operations.OrderedMachine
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

/-- A uniform transfer retains its absolute cutoff and the full checkpoint
family. Admitted evidence covers every fuel and display under the host
contract. A reached transfer applies only to this world, display and fuel.
An ordered layout must pass the machine scope check to transfer. On
success its checkpoint equality holds at every fuel of at least two. -/
inductive MachineTransfer (proof : MoveProof ps p q) (w : World) (d : Display) (fuel : Nat) where
  | uniform (cutoff : Nat) (enough : cutoff ≤ fuel) (same : SameScheduleFrom cutoff p q)
      (ordered : (proof matches .ordered _) = true → cutoff ≤ 2)
  | admitted (licensed : (proof matches .admitted _) = true) (hw : HostPromise.Worlds ps w)
      (same : SameScheduleIn (HostPromise.Worlds ps) 0 p q)
  | reached (behavioral : (proof matches .behavioral ..) = true)
      (same : beforeJobs w d fuel p = beforeJobs w d fuel q)

namespace MachineTransfer

variable {proof : MoveProof ps p q} {fuel : Nat}

theorem before (result : MachineTransfer proof w d fuel) :
    beforeJobs w d fuel p = beforeJobs w d fuel q := by
  cases result with
  | uniform _ enough same _ => exact same.before w d enough
  | admitted _ hw same => exact same w hw d fuel
  | reached _ same => exact same

theorem run (result : MachineTransfer proof w d fuel) :
    Machine.runProgram w d fuel p = Machine.runProgram w d fuel q :=
  MachineCheckpoint.transfer result.before

theorem ordered (inOrder : (proof matches .ordered _) = true)
    (result : MachineTransfer proof w d fuel) : SameSchedule p q := by
  cases result with
  | uniform _ _ same bound =>
    have le := bound inOrder
    exact fun v display n => same.before v display (by omega)
  | admitted _ _ _ | reached _ _ => cases proof <;> contradiction

end MachineTransfer

/-- Use the saved links and placement decision. Reuse an all-fuel
machine proof directly. For a displaced behavioral layout, try the saved
script uniformly before checking it in the selected world and display. -/
def decideTransfer (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (d : Display) (n : Nat) : Except String (MachineTransfer layout.proof w d (n+8)) := do
  let ordered (saved : SavedOrder p q) : Except String (MachineTransfer layout.proof w d (n+8)) :=
    match saved.machine.get with
    | none => Except.error "unsupported ordered machine scope"
    | some (_, some ⟨all⟩) => .ok (.uniform 0 (Nat.zero_le _) all (fun _ => Nat.zero_le _))
    | some (⟨ev⟩, none) => .ok (.uniform 2 (by omega) (ev.schedule layout.pair) (fun _ => Nat.le_refl 2))
  match h : layout.proof with
  | .machine same => return .uniform 0 (Nat.zero_le _) same (fun _ => Nat.zero_le _)
  | .admitted same => return .admitted (by simp [h]) hw same
  | .unchanged same =>
    return .uniform 0 (Nat.zero_le _) (fun v display m => congrArg (beforeJobs v display (m+0)) same)
      (fun _ => Nat.zero_le _)
  | .ordered saved => ordered saved
  | .behavioral _ _ plan =>
    let pair := layout.pair
    let count := MachineFamily.exchangeCount (active pair.before) (active pair.after)
    if count == 0 then
      let ⟨checked⟩ ← (checkOrderedPair pair).mapError (·.reason)
      return ← ordered checked.save
    if let .ok checked := SuspendExchange.checkPair pair count n plan then
      return .uniform (n+8) (Nat.le_refl _) checked.schedule (by simp [h])
    let some ⟨same⟩ := reachedFrom pair d n plan (.admitted hw) | throw "unsupported machine exchange"
    return .reached (by simp [h]) same

def transferUnits (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (d : Display) (n : Nat) :
    Except String (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q)) := do
  return ⟨(← decideTransfer hw layout d n).before⟩

/-- For ordered layouts the scope check decides transfer independently
of the reference world and startup bound. -/
theorem transferUnits_ordered (hw : HostPromise.Worlds ps w) (pair : CheckedProbePair p q)
    (links : SavedOrder p q)
    (d : Display) (n : Nat) :
    (transferUnits hw ⟨pair, .ordered links⟩ d n).isOk =
      (CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩).isSome := by
  cases hit : links.machine.get with
  | none => simp only [transferUnits, decideTransfer, CheckedSchedule.ordered?, hit]; rfl
  | some ev =>
    obtain ⟨⟨evidence⟩, all⟩ := ev
    cases all <;> simp only [transferUnits, decideTransfer, CheckedSchedule.ordered?, hit] <;> rfl

/-- Equality extends through the same job drain. Normal completion still
requires a separate witness from the reference execution. -/
def checkMachineTransfer (hw : HostPromise.Worlds ps w) (layout : CheckedSchedule ps p q)
    (d : Display) (n : Nat) :
    Except String (PLift (Machine.runProgram w d (n+8) p = Machine.runProgram w d (n+8) q)) := do
  let result ← (decideTransfer hw layout d n).mapError ("cannot transfer startup: " ++ ·)
  return ⟨result.run⟩

/-- Preserve the universal machine proof on an ordered layout, independently
of the particular reference world that witnesses normal completion. -/
structure CertifiedStartup (proof : MoveProof ps p q) (display : Display) : Prop where
  matched : MatchedStartup ps p q display
  ordered : (proof matches .ordered _) = true → SameSchedule p q
  exactLevel : proof.strength = .allOutcomes

/-- Transfer the completed reference run to the actual installed candidate.
Equality through the drain alone would also relate matching stops. -/
def checkStartup
    (completed : StartupCompletes ps p d w referenceFuel)
    (layout : CheckedSchedule ps p q)
    (exactLevel : layout.proof.strength = .allOutcomes) :
    Except String (PLift (CertifiedStartup layout.proof d)) := do
  let result ← (decideTransfer completed.1 layout d (referenceFuel - 8)).mapError
    ("cannot transfer startup: " ++ ·)
  return ⟨completed.transfer result.run, fun h => result.ordered h, exactLevel⟩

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
  match hit : Machine.runProgram w state.startupDisplay referenceFuel state.installed with
  | .ok () final =>
    let ⟨checked⟩ ← checkStartup (w := w) (d := state.startupDisplay) ⟨hw, final, hit⟩ layout exactLevel
    return ⟨checked.matched⟩
  | _ => throw "machine startup did not complete normally"

end EsmSplit.Approaches.Operations

end

module

public import Operations.MachineFamily
public import EsmSplit.CoreJS.MachineShared

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS CoreJS.LinkedBehavior OrderedMachine

variable {w : World} {p q : Program} {d : Display} {fuel : Nat} {ps : List HostPromise}

theorem sharedEnd (l : CheckedLink p w d) {r : Res w Unit}
    (hit : Machine.runUnits .shared fuel (unitsOf l.linked) l.ready = r) (nf : r ≠ .fuel) :
    Ends w d p r ∧ beforeJobs w d fuel p = r := by
  have both (mode : Bool) : Machine.runUnits mode fuel (unitsOf l.linked) l.ready = r := by
    rcases Machine.sharedUnits mode fuel (unitsOf l.linked) l.ready with h | h
    · exact False.elim (nf (hit.symm.trans h))
    · exact h.symm.trans hit
  refine ⟨?_, by simp only [beforeJobs, M.bind_apply, l.equation, both true]⟩
  have same : Machine.runProgram false w d fuel p = r := by
    simp only [Machine.runProgram, M.bind_apply, l.equation, both false]
  rcases Machine.runProgram_sound w d fuel p with h | ⟨k, hk⟩
  · exact False.elim (nf (same.symm.trans h))
  · exact ⟨k, (hk k (Nat.le_refl _)).trans same, nf⟩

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

/-- An ordered layout needs a scope proof, even if both executions happen
to complete synchronously. Return `none` only for a displaced unit whose
exchange still needs a synchronous preservation proof. -/
def transferUnits (ps : List HostPromise) (l : CheckedLink p w d)
    (r : CheckedLink q w d) (n : Nat) (layout : Option (CheckedSchedule ps p q) := none)
    (contract : MachineProjection.Contract w := .empty) :
    Except String (Option (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q))) := do
  let ordered (schedule : CheckedSchedule ps p q) :=
    match schedule.ordered? with
    | none => Except.error "unsupported ordered machine scope"
    | some ⟨ev⟩ => .ok (some (PLift.up (ev.schedule schedule.pair w d (n+6))))
  if let some schedule := layout then
    if schedule.proof matches .ordered _ then return ← ordered schedule
  let pair ← match layout with
    | some checked => pure checked.pair
    | none => checkProbePair p q
  let count := MachineFamily.exchangeCount (active pair.before) (active pair.after)
  if count == 0 then
    -- A bare pair or the initial reflexive layout has no ordered witness.
    let checked ← checkLinkedMove ps pair
    ordered ⟨pair, checked.proof⟩
  else
    let plan := match layout with
      | some ⟨_, .behavioral _ _ plan⟩ => plan
      | _ => ExactProjectedSwap.scriptFor (active pair.before) (active pair.after)
    if let .ok ⟨checked⟩ := MachineFamily.schedule pair count then
      if let .ok ⟨prefixRuns⟩ := SuspendExchange.checkPrefix pair.before.ready n
          ((active pair.before).take count) ((active pair.after).take count) plan then
        return some ⟨checked.before prefixRuns w d⟩
    let some ⟨same⟩ := reachedFrom pair l r n plan contract | return none
    return some ⟨by simp only [beforeJobs, M.bind_apply, l.equation, r.equation, same]⟩

/-- Only a remaining exchange may use the shared fragment. Both runs
must stay in it, and the supplied guarantee must identify their endings. -/
def beforeTransfer (ps : List HostPromise) (l : CheckedLink p w d) (r : CheckedLink q w d)
    (n : Nat) (layout : Option (CheckedSchedule ps p q))
    (agree : ∀ a b, Ends w d p a → Ends w d q b → Except String (PLift (a = b)))
    (contract : MachineProjection.Contract w := .empty) :
    Except String (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q)) := do
  if let some proof ← transferUnits ps l r n layout contract then return proof
  let left := Machine.runUnits .shared (n+8) (unitsOf l.linked) l.ready
  if a : left matches .fuel then throw "source leaves the shared machine fragment"
  else
    let right := Machine.runUnits .shared (n+8) (unitsOf r.linked) r.ready
    if b : right matches .fuel then throw "candidate leaves the shared machine fragment"
    else
      have nl : left ≠ .fuel := fun e => a (by rw [e])
      have nr : right ≠ .fuel := fun e => b (by rw [e])
      have hl := sharedEnd (fuel := n+8) l rfl nl
      have hr := sharedEnd (fuel := n+8) r rfl nr
      let ⟨same⟩ ← agree left right hl.1 hr.1
      return ⟨hl.2.trans (same.trans hr.2.symm)⟩

/-- For ordered layouts the scope check decides transfer at every startup
bound, regardless of the world or the synchronous preservation guarantee. -/
theorem beforeTransfer_ordered (pair : CheckedProbePair p q)
    (links : HoistedFunctionLink.OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat)
    (contract : MachineProjection.Contract w)
    (agree : ∀ a b, Ends w d p a → Ends w d q b → Except String (PLift (a = b))) :
    (beforeTransfer ps l r n (some ⟨pair, .ordered links⟩) agree contract).isOk =
      (CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩).isSome := by
  cases hit : CheckedSchedule.ordered? (ps := ps) ⟨pair, .ordered links⟩ <;>
    simp only [beforeTransfer, transferUnits, hit, ↓reduceIte] <;> rfl

/-- An all-outcomes certificate also covers synchronous throws and stops. -/
def checkBeforeJobs (holds : Strength.Holds .allOutcomes (HostPromise.Worlds ps) p q)
    (hw : HostPromise.Worlds ps w) (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat)
    (layout : Option (CheckedSchedule ps p q) := none) :
    Except String (PLift (beforeJobs w d (n+8) p = beforeJobs w d (n+8) q)) :=
  beforeTransfer ps l r n layout (contract := .admitted hw) fun left _ hl hr => .ok ⟨by
    have transferred : Ends w d q left := by
      obtain ⟨k, hit, nf⟩ := hl
      exact ⟨k, (holds w hw d k).symm.trans hit, nf⟩
    exact transferred.unique hr⟩

def transferSchedule (ps : List HostPromise) (l : CheckedLink p w d)
    (r : CheckedLink q w d) (n : Nat) :
    Option (PLift (Machine.runProgram true w d (n+8) p = Machine.runProgram true w d (n+8) q)) := do
  let some ⟨same⟩ ← (transferUnits ps l r n).toOption | none
  return ⟨MachineCheckpoint.transfer same⟩

/-- Weaker preservation only needs the normal synchronous branch for
startup. A schedule proof can also relate two incomplete executions. -/
def checkMachineTransfer {strength : Strength}
    (holds : strength.Holds (HostPromise.Worlds ps) p q) (hw : HostPromise.Worlds ps w)
    (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat)
    (layout : Option (CheckedSchedule ps p q) := none) :
    Except String (PLift (Machine.runProgram true w d (n+8) p = Machine.runProgram true w d (n+8) q)) := do
  let ⟨same⟩ ← (beforeTransfer ps l r n layout (contract := .admitted hw) fun
    | .ok () s, .ok () _, hl, hr => .ok ⟨((holds.preserves.1 w hw d s).mp hl).unique hr⟩
    | .ok .., _, _, _ => .error "candidate leaves the shared machine fragment"
    | _, _, _, _ => .error "source leaves the shared machine fragment").mapError ("cannot transfer startup: " ++ ·)
  return ⟨MachineCheckpoint.transfer same⟩

/-- Preserve the universal machine proof on an ordered layout, independently
of the particular reference world that witnesses normal completion. -/
structure CertifiedStartup (proof : MoveProof ps p q) (display : Display) : Prop where
  matched : MatchedStartup ps p q display
  ordered : (proof matches .ordered _) = true → SameSchedule p q

/-- Recover the evidence from the very decision that transferred the checkpoint.
No further scope check or execution is needed. -/
theorem ordered_of_transfer (layout : CheckedSchedule ps p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d) (n : Nat)
    (agree : ∀ a b, Ends w d p a → Ends w d q b → Except String (PLift (a = b)))
    (contract : MachineProjection.Contract w)
    (hit : (beforeTransfer ps l r n (some layout) agree contract).isOk = true)
    (ordered : (layout.proof matches .ordered _) = true) : SameSchedule p q := by
  obtain ⟨pair, links | _⟩ := layout
  · rw [beforeTransfer_ordered] at hit
    obtain ⟨⟨evidence⟩, _⟩ := Option.isSome_iff_exists.mp hit
    exact evidence.schedule pair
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
  match hit : checkBeforeJobs (exactLevel ▸ layout.proof.holds) completed.1 l r (referenceFuel - 8)
      (some layout) with
  | .error why => throw ("cannot transfer startup: " ++ why)
  | .ok ⟨same⟩ =>
    return ⟨completed.transfer (MachineCheckpoint.transfer same), by
      unfold checkBeforeJobs at hit
      exact ordered_of_transfer layout l r (referenceFuel - 8) _ (.admitted completed.1) (by rw [hit]; rfl)⟩

/-- Check a supplied admitted world, including the jobs it schedules. -/
def checkWorldStartup {strength : Strength} (d : Display)
    (holds : strength.Holds (HostPromise.Worlds ps) p q)
    (hw : HostPromise.Worlds ps w) :
    Except String (PLift (MatchedStartup ps p q d)) := do
  let l := (← checkLink p).forWorld w d
  let r := (← checkLink q).forWorld w d
  let ⟨same⟩ ← checkMachineTransfer holds hw l r (referenceFuel - 8)
  match hit : Machine.runProgram true w d referenceFuel p with
  | .ok () final =>
    have completed : StartupCompletes ps p d w referenceFuel := ⟨hw, final, hit⟩
    return ⟨completed.transfer same⟩
  | _ => throw "machine startup did not complete normally"

end EsmSplit.Approaches.Operations

end

module

public import Operations.ReachedBatch
public import Operations.PairedComparison
import all Operations.ReachedBatch
import all Operations.BatchSelection
import all Operations.Move
import all Operations.Graph
import all Operations.Schedule
import all EsmSplit.CoreJS.LinkedPivotCertificate

namespace EsmSplit.Approaches.Operations.BatchSelection.OfferTree

open CoreJS CoreJS.LinkedBehavior

public structure Batch where
  existing : List String
  moves : List MoveOperation
  rows : List (String × List String)
  order : BatchOrder

/-- Per-link naming and source-write filters, together with the direction
of admission needed to use a reduced certificate under the graph contract. -/
public def effectiveFor (ps : List HostPromise) (pair : CheckedProbePair p q) :
    (qs : List HostPromise) ×' (∀ w, HostPromise.Worlds ps w → HostPromise.Worlds qs w) := Id.run do
  let rows := OrderedMachine.scheduleRows pair
  let named : (qs : List HostPromise) ×' (∀ w, HostPromise.Worlds ps w → HostPromise.Worlds qs w) :=
    if (captureConflict? rows.before.full rows.after.full).isSome then
      ⟨ps.filter (fun p => !(p matches .observations .. | .intrinsic .. | .unreplacedBinding ..)),
        fun _ hw p hp => hw p (List.mem_filter.mp hp).1⟩
    else ⟨ps, fun _ hw => hw⟩
  let writes := writtenReads named.1 rows.before.full
  if writes.isEmpty then return named
  let reduced := HostPromise.withoutReads writes named.1
  return ⟨reduced.1, fun w hw => reduced.2 w (named.2 w hw)⟩

/-- The chooser accepts only checkers whose successful payload proves full
motion under the graph contract and both export obligations. -/
public structure Policy (s : GraphState) where
  Cert : MotionAttempt s → Type
  check : (a : MotionAttempt s) → Except Refusal (Cert a)
  sound : ∀ a (c : Cert a), check a = .ok c →
    Strength.Holds .allOutcomes (HostPromise.Worlds s.promises) s.installed a.candidate ∧
    SameExports s.installed a.candidate ∧ PreservesPublicExports s.before.modules s.installed a.candidate

@[expose] public def unconditional (s : GraphState) : Policy s where
  Cert a := PairedComparison.Certified s a.candidate
  check a := PairedComparison.certify s a.pair a.checkExports
  sound _ c _ := ⟨(c.motion.exactLayout s.promises).allOutcomes, c.entry, c.publicExports⟩

public structure AcceptedBy (s : GraphState) (b : Batch) (policy : Policy s) where
  flag : Bool
  a : MotionAttempt s
  seen : s.observeBeforeMotion b.existing b.moves b.rows b.order flag = .ok a
  cert : policy.Cert a
  certified : policy.check a = .ok cert

public abbrev Accepted (s : GraphState) (b : Batch) := AcceptedBy s b (unconditional s)

public theorem AcceptedBy.sound (win : AcceptedBy s b policy) :
    Strength.Holds .allOutcomes (HostPromise.Worlds s.promises) s.installed win.a.candidate ∧
    SameExports s.installed win.a.candidate ∧ PreservesPublicExports s.before.modules s.installed win.a.candidate :=
  policy.sound win.a win.cert win.certified

public structure Cell (α : Type) where
  original : Thunk (Reached.Check Unit)
  alternative : Thunk (Except Refusal α)
  /-- Diagnostic only. Kept lazy even when the checker has already selected a winner. -/
  effective : Thunk (Option (List HostPromise))

public inductive Gate (α : Type) where
  | preserve | equalOrder | planFailed (why : Refusal) | offered (a : Cell α)

public inductive Tree (α : Type) where
  | prepareFailed (why : Refusal) | planFailed (why : Refusal)
  | ready (first : Cell α) (kept : Thunk (Gate α))

private def onOk (r : Except Refusal α) (bad : Refusal → β) (good : ∀ x, r = .ok x → β) : β :=
  match r with
  | .error why => bad why
  | .ok x => good x rfl

private theorem onOk_ok {r : Except Refusal α} (h : r = .ok x) (bad good) :
    @onOk α β r bad good = good x h := by subst r; rfl

private theorem onOk_error {r : Except Refusal α} (h : r = .error e) (bad good) :
    @onOk α β r bad good = bad e := by subst r; rfl

private def early (why : Refusal) : Cell α :=
  ⟨Thunk.mk fun _ => .beforeLink why, Thunk.mk fun _ => .error why, Thunk.mk fun _ => none⟩

private def attempt (s : GraphState) (b : Batch) (p : BatchPlan) (prep : PreparedLayout s) : MotionAttempt s :=
  ⟨prep.parts, prep.program, prep.candidate, prep.pair, prep.exportGate b.order p.2,
    Thunk.mk fun _ => (prep.resume b.order p.2).map (·.layout.strength)⟩

private theorem attempt_seen (s : GraphState) (b : Batch) (flag : Bool) (p : BatchPlan)
    (hp : s.planBatch s.parts b.existing b.moves b.rows b.order flag = .ok p)
    {prep} (hl : s.preparePlanned b.moves b.order p = .ok prep) :
    s.observeBeforeMotion b.existing b.moves b.rows b.order flag = .ok (attempt s b p prep) := by
  obtain ⟨parts, ids⟩ := p
  simp [GraphState.observeBeforeMotion, GraphState.prepareInspection, hp, hl, attempt, bind, Except.bind,
    pure, Except.pure]

private def cell (s : GraphState) (b : Batch) (policy : Policy s) (flag : Bool) (p : BatchPlan)
    (hp : s.planBatch s.parts b.existing b.moves b.rows b.order flag = .ok p) : Cell (AcceptedBy s b policy) :=
  onOk (s.preparePlanned b.moves b.order p) early fun prep hl =>
    let a := attempt s b p prep
    let original := Thunk.mk fun _ =>
      Reached.Check.linked prep.parts () (prep.resume b.order p.2) (fun _ => Reached.resume_parts prep)
    let alternative := Thunk.mk fun _ =>
      onOk (policy.check a) Except.error fun cert hc =>
        Except.ok ⟨flag, a, attempt_seen s b flag p hp hl, cert, hc⟩
    let effective := Thunk.mk fun _ => some (effectiveFor s.promises a.pair).1
    ⟨original, alternative, effective⟩

private def gate (s : GraphState) (b : Batch) (policy : Policy s) (plan : Bool → Except Refusal BatchPlan)
    (hp : s.prepareBatch s.parts b.existing b.moves b.rows b.order = .ok plan) (p : BatchPlan) :
    Gate (AcceptedBy s b policy) :=
  if b.order = .preserve then .preserve else
  onOk (plan true) Gate.planFailed fun k hk =>
    if (s.together k.1).evalOrder == (s.together p.1).evalOrder then .equalOrder else
    .offered (cell s b policy true k (by simpa [GraphState.planBatch, hp, bind, Except.bind] using hk))

/-- Retain this tree to share preparation, the retained plan/link and both
independent verdict thunks between the two projections. -/
public def buildWith (s : GraphState) (b : Batch) (policy : Policy s) : Tree (AcceptedBy s b policy) :=
  onOk (s.prepareBatch s.parts b.existing b.moves b.rows b.order) Tree.prepareFailed fun plan hp =>
    onOk (plan false) Tree.planFailed fun p hf =>
      .ready (cell s b policy false p (by simpa [GraphState.planBatch, hp, bind, Except.bind] using hf))
        (Thunk.mk fun _ => gate s b policy plan hp p)

public abbrev build (s : GraphState) (b : Batch) := buildWith s b (unconditional s)

private def originalGate : Gate α → Reached.Retry Unit
  | .preserve => .preserve
  | .equalOrder => .equalOrder
  | .planFailed e => .planFailed e
  | .offered k => .checked k.original.get

public def original : Tree α → Reached.Trace Unit
  | .prepareFailed e => .prepareFailed e
  | .planFailed e => .plainPlanFailed e
  | .ready p k =>
    let first := p.original.get
    .checked first (if Reached.full first.result then .full else originalGate k.get)

public inductive Path where
  | noPlain | full | preserve | equalOrder | planFailed | offered
  deriving DecidableEq, Repr

public structure Decision (α : Type) where
  path : Path
  result : Except Refusal α

/-- Every paired success carries a full-strength proof. A consumer can use
the winning certificate directly, without forcing the original motion thunk. -/
public def alternative {s b} {policy : Policy s} : Tree (AcceptedBy s b policy) → Decision (AcceptedBy s b policy)
  | .prepareFailed e | .planFailed e => ⟨.noPlain, .error e⟩
  | .ready p k =>
    match p.alternative.get with
    | .ok w => ⟨.full, .ok w⟩
    | .error why =>
      let pick := fun r => preferRequests (fun _ : AcceptedBy s b policy => .allOutcomes) combined (.error why) (fun _ => r)
      match k.get with
      | .preserve => ⟨.preserve, pick none⟩
      | .equalOrder => ⟨.equalOrder, pick none⟩
      | .planFailed e => ⟨.planFailed, pick (some (.error e))⟩
      | .offered a => ⟨.offered, pick (some a.alternative.get)⟩

private theorem cell_eq (s : GraphState) (b : Batch) (policy : Policy s) (flag p hp) :
    (cell s b policy flag p hp).original.get = Reached.check s b.moves b.order flag p (fun _ _ _ _ => ()) := by
  cases hl : s.preparePlanned b.moves b.order p with
  | error => simp [cell, onOk_error hl, Reached.check, hl, early, Thunk.get]
  | ok => simp [cell, onOk_ok hl, Reached.check, hl, Thunk.get]

private theorem gate_eq (s : GraphState) (b : Batch) (policy : Policy s) (plan hp p) :
    originalGate (gate s b policy plan hp p) = Reached.retry s b.moves b.order plan p (fun _ _ _ _ => ()) := by
  by_cases ho : b.order = .preserve
  · simp [gate, Reached.retry, ho, originalGate]
  · cases hk : plan true with
    | error => simp [gate, Reached.retry, ho, onOk_error hk, hk, originalGate]
    | ok k =>
      by_cases he : (s.together k.1).evalOrder = (s.together p.1).evalOrder <;>
        simp [gate, Reached.retry, ho, onOk_ok hk, hk, he, originalGate, cell_eq]

public theorem original_eq (s : GraphState) (b : Batch) (policy : Policy s := unconditional s) :
    original (buildWith s b policy) = Reached.observe s b.existing b.moves b.rows b.order (fun _ _ _ _ => ()) := by
  cases hp : s.prepareBatch s.parts b.existing b.moves b.rows b.order with
  | error => simp [buildWith, onOk_error hp, Reached.observe, hp, original]
  | ok plan =>
    cases hf : plan false with
    | error => simp [buildWith, onOk_ok hp, onOk_error hf, Reached.observe, hp, hf, original]
    | ok p =>
      simp only [buildWith, onOk_ok hp, onOk_ok hf, Reached.observe, hp, hf, original, cell_eq]
      simp only [Thunk.get, gate_eq]

public theorem erase_result (s : GraphState) (b : Batch) (policy : Policy s := unconditional s) :
    (original (buildWith s b policy)).result.map Prod.snd = s.apply (.batch b.moves b.rows b.order) b.existing := by
  rw [original_eq s b policy]
  exact Reached.erase_result ..

public theorem offered_iff {s b} {policy : Policy s} (p : Cell (AcceptedBy s b policy)) (k : Thunk (Gate (AcceptedBy s b policy))) :
    (alternative (.ready p k)).path = .offered ↔
      (∃ why, p.alternative.get = .error why) ∧ ∃ a, k.get = .offered a := by
  cases hf : p.alternative.get <;> cases hg : k.get <;> simp [alternative, hf, hg]

end EsmSplit.Approaches.Operations.BatchSelection.OfferTree

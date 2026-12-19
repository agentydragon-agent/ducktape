module

public import Operations.ReachedBatch
import all Operations.ReachedBatch
import all Operations.BatchSelection
import all Operations.Move
import all Operations.Graph

namespace EsmSplit.Approaches.Operations.BatchSelection.OfferTree

open CoreJS CoreJS.LinkedBehavior

/-- Motion on the reached pair. A successful alternative motion check is
always followed by the ordinary entry and public export checks. -/
public abbrev Validate (s : GraphState) :=
  (q : Program) → CheckedProbePair s.installed q → Except Refusal Strength

public structure Cell where
  original : Thunk (Reached.Check Unit)
  alternative : Thunk (Except Refusal Strength)

private def early (e : Refusal) : Cell :=
  ⟨Thunk.mk fun _ => .beforeLink e, Thunk.mk fun _ => .error e⟩

private def cell (s : GraphState) (moves : List MoveOperation) (order : BatchOrder)
    (p : BatchPlan) (validate : Validate s) : Cell :=
  match s.checkBatchOrder order p.1 with
  | .error e => early e
  | .ok _ =>
    match s.beforeMotion p.1 moves with
    | .error e => early (batchRefusal order p.2 .other e)
    | .ok prep =>
      let original := Thunk.mk fun _ =>
        Reached.Check.linked prep.parts () (prep.resume order p.2) (fun _ => Reached.resume_parts prep)
      let alternative := Thunk.mk fun _ => do
        let rank ← validate prep.candidate prep.pair
        if ok : exportsMatchFrom prep.pair.before prep.pair.after then
          let _ ← (prep.checkExports (prep.pair.sameExports ok)).mapError (batchRefusal order p.2 .other)
          return rank
        else throw (Refusal.ofReason "entry exports differ")
      ⟨original, alternative⟩

public inductive Gate where
  | preserve | equalOrder | planFailed (e : Refusal) | offered (a : Cell)

public inductive Tree where
  | prepareFailed (e : Refusal)
  | planFailed (e : Refusal)
  | ready (first : Cell) (kept : Thunk Gate)

private def gate (s : GraphState) (moves : List MoveOperation) (order : BatchOrder)
    (plan : Bool → Except Refusal BatchPlan) (p : BatchPlan) (validate : Validate s) : Gate :=
  if order = .preserve then .preserve else
  match plan true with
  | .error e => .planFailed e
  | .ok k =>
    if (s.together k.1).evalOrder == (s.together p.1).evalOrder then .equalOrder
    else .offered (cell s moves order k validate)

/-- One prepared planner, one memoized retained plan/link, two separately
suspended verdicts on each shared link. -/
public def build (s : GraphState) (existing : List String) (moves : List MoveOperation)
    (rows : List (String × List String)) (order : BatchOrder) (validate : Validate s) : Tree :=
  match s.prepareBatch s.parts existing moves rows order with
  | .error e => .prepareFailed e
  | .ok plan =>
    match plan false with
    | .error e => .planFailed e
    | .ok p => .ready (cell s moves order p validate) (Thunk.mk fun _ => gate s moves order plan p validate)

private def originalGate : Gate → Reached.Retry Unit
  | .preserve => .preserve
  | .equalOrder => .equalOrder
  | .planFailed e => .planFailed e
  | .offered k => .checked k.original.get

public def original : Tree → Reached.Trace Unit
  | .prepareFailed e => .prepareFailed e
  | .planFailed e => .plainPlanFailed e
  | .ready p k =>
    let first := p.original.get
    .checked first (if Reached.full first.result then .full else originalGate k.get)

public inductive Path where
  | noPlain | full | preserve | equalOrder | planFailed | offered
  deriving DecidableEq, Repr

public structure Decision where
  path : Path
  result : Except Refusal (Bool × Strength)

public def alternative : Tree → Decision
  | .prepareFailed e | .planFailed e => ⟨.noPlain, .error e⟩
  | .ready p k =>
    let first := p.alternative.get
    let pick := fun (kept : Option (Except Refusal Strength)) =>
      preferRequests Prod.snd combined (first.map (false, ·)) fun _ => kept.map (·.map (true, ·))
    if first.toOption.any (· == .allOutcomes) then ⟨.full, first.map (false, ·)⟩ else
    match k.get with
    | .preserve => ⟨.preserve, pick none⟩
    | .equalOrder => ⟨.equalOrder, pick none⟩
    | .planFailed e => ⟨.planFailed, pick (some (.error e))⟩
    | .offered a => ⟨.offered, pick (some a.alternative.get)⟩

private theorem cell_eq (s : GraphState) (moves order) (p : BatchPlan) (validate : Validate s) (flag : Bool) :
    (cell s moves order p validate).original.get = Reached.check s moves order flag p (fun _ _ _ => ()) := by
  cases ho : s.checkBatchOrder order p.1 <;> cases hp : s.beforeMotion p.1 moves <;>
    simp [cell, early, Reached.check, ho, hp, Thunk.get]

private theorem gate_eq (s : GraphState) (moves order plan p) (validate : Validate s) :
    originalGate (gate s moves order plan p validate) = Reached.retry s moves order plan p (fun _ _ _ => ()) := by
  by_cases ho : order = .preserve
  · simp [gate, Reached.retry, ho, originalGate]
  · cases hk : plan true with
    | error => simp [gate, Reached.retry, ho, hk, originalGate]
    | ok k =>
      by_cases he : (s.together k.1).evalOrder = (s.together p.1).evalOrder <;>
        simp [gate, Reached.retry, ho, hk, he, originalGate, cell_eq s moves order k validate true]

/-- Equal even before discarding the tagged winner and the reach trace. -/
public theorem original_eq (s : GraphState) (existing moves rows order) (validate : Validate s) :
    original (build s existing moves rows order validate) = Reached.observe s existing moves rows order (fun _ _ _ => ()) := by
  cases hp : s.prepareBatch s.parts existing moves rows order with
  | error => simp [build, Reached.observe, hp, original]
  | ok plan =>
    cases hf : plan false with
    | error => simp [build, Reached.observe, hp, hf, original]
    | ok p =>
      simp only [build, Reached.observe, hp, hf, original, cell_eq s moves order p validate false]
      simp only [Thunk.get, gate_eq]

public theorem erase_result (s : GraphState) (existing moves rows order) (validate : Validate s) :
    (original (build s existing moves rows order validate)).result.map Prod.snd =
      s.apply (.batch moves rows order) existing := by
  rw [original_eq]
  exact Reached.erase_result ..

/-- No original verdict appears in the alternative reach condition. -/
public theorem offered_iff (p : Cell) (k : Thunk Gate) :
    (alternative (.ready p k)).path = .offered ↔
      p.alternative.get.toOption.any (· == .allOutcomes) = false ∧ ∃ a, k.get = .offered a := by
  cases hf : p.alternative.get.toOption.any (· == .allOutcomes) <;> cases hg : k.get <;>
    simp [alternative, hf, hg]

end EsmSplit.Approaches.Operations.BatchSelection.OfferTree

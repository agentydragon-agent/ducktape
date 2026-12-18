module

public import Operations.Graph
import all Operations.Move
import all Operations.Graph

namespace EsmSplit.Approaches.Operations.BatchSelectionTest

open CoreJS.LinkedBehavior

/-- Tag the alternatives. Strength and both error payloads pass through unchanged. -/
public def tagged {ε α : Type} (rank : α → Strength) (combine : ε → ε → ε)
    (first : Except ε α) (retry : Unit → Option (Except ε α)) : Except ε (Bool × α) :=
  preferRequests (rank ∘ Prod.snd) combine (first.map (false, ·))
    fun u => (retry u).map (·.map (true, ·))

/-- Independent of graph planning or retry eligibility. In particular, an
error on either side is the *same error value*, not just the same message. -/
public theorem erase {ε α} (rank : α → Strength) (combine : ε → ε → ε)
    (first : Except ε α) (retry : Unit → Option (Except ε α)) :
    (tagged rank combine first retry).map Prod.snd = preferRequests rank combine first retry := by
  cases first with
  | error err =>
    cases h : retry () with
    | none => simp [tagged, preferRequests, h, Except.map]
    | some r => cases r <;> simp [tagged, preferRequests, h, Except.map]
  | ok a =>
    by_cases full : rank a = .allOutcomes
    · simp [tagged, preferRequests, full, Except.map]
    · cases h : retry () with
      | none => simp [tagged, preferRequests, full, h, Except.map]
      | some r =>
        cases r with
        | error e => simp [tagged, preferRequests, full, h, Except.map]
        | ok b =>
          by_cases tie : (rank a).meet (rank b) = rank b <;>
            simp [tagged, preferRequests, full, h, tie, Except.map]

public theorem allOutcomes_first {ε α} {rank : α → Strength} {combine : ε → ε → ε}
    {x : α} {retry} (full : rank x = .allOutcomes) :
    tagged rank combine (.ok x) retry = .ok (false, x) := by
  simp [tagged, preferRequests, Except.map, full]

public theorem origin {ε α} {rank : α → Strength} {combine : ε → ε → ε}
    {first retry flag x} (chosen : tagged rank combine first retry = .ok (flag, x)) :
    if flag then retry () = some (.ok x) else first = .ok x := by
  rcases preferRequests_checked chosen with a | b
  · cases first <;> simp_all [Except.map]
  · cases h : retry () with
    | none => simp [h] at b
    | some r => cases r <;> simp_all [Except.map]

private abbrev Plan := Array GraphPart × List (List GraphUnitId)

/-- Exactly the alternative supplied to preferRequests by GraphState.batch.
The projection proof below typechecks this gate against that definition. -/
private noncomputable def offer (s : GraphState) (moves : List MoveOperation) (order : BatchOrder)
    (plan : Bool → Except Refusal Plan) (plain : Plan) (_ : Unit) : Option (Except Refusal GraphState) :=
  if order = .preserve then none else
  match plan true with
  | .error why => some (.error why)
  | .ok kept =>
    if (s.together kept.1).evalOrder == (s.together plain.1).evalOrder then none
    else some (s.checkBatch moves order kept)

public noncomputable def batch (s : GraphState) (existing : List String) (moves : List MoveOperation)
    (rows : List (String × List String)) (order : BatchOrder) : Except Refusal (Bool × GraphState) := do
  let plan ← s.prepareBatch s.parts existing moves rows order
  let plain ← plan false
  tagged (·.layout.strength) Refusal.bothFailed (s.checkBatch moves order plain) (offer s moves order plan plain)

/-- Erasing the winner recovers the actual public operation, including failed
preparation, the preserve and equal-order gates, and combined diagnostics. -/
public theorem batch_erase (s : GraphState) (existing moves rows order) :
    (batch s existing moves rows order).map Prod.snd = s.apply (.batch moves rows order) existing := by
  cases hp : s.prepareBatch s.parts existing moves rows order with
  | error why => simp [batch, GraphState.apply, GraphState.batch, hp, bind, Except.bind, Except.map]
  | ok plan =>
    cases hf : plan false <;>
      simp only [batch, GraphState.apply, GraphState.batch, hp, hf, bind, Except.bind, Except.map]
    exact erase _ _ _ _

/-- Refusal erasure works in both directions on the entire diagnostic record. -/
public theorem refused_iff {s : GraphState} {existing moves rows order why} :
    batch s existing moves rows order = .error why ↔
      s.apply (.batch moves rows order) existing = .error why := by
  rw [← batch_erase]
  cases batch s existing moves rows order <;> simp [Except.map]

/-- On a closed gate even the tag is determined. For the equal-order gate both
plans must exist: a failure while planning the retry is itself an offer. -/
public theorem suppressed {s : GraphState} {existing moves rows order}
    (gate : order = .preserve ∨ ∃ p q,
      s.FromBatchPlan existing moves rows order false p ∧
      s.FromBatchPlan existing moves rows order true q ∧
      (CoreJS.Program.mk s.entry (p.toList.flatMap (·.modules))).evalOrder =
        (CoreJS.Program.mk s.entry (q.toList.flatMap (·.modules))).evalOrder) :
    batch s existing moves rows order = (s.apply (.batch moves rows order) existing).map (false, ·) := by
  rw [← batch_erase]
  cases hp : s.prepareBatch s.parts existing moves rows order with
  | error e => simp [batch, hp, bind, Except.bind, Except.map]
  | ok plan =>
    cases hf : plan false with
    | error e => simp [batch, hp, hf, bind, Except.bind, Except.map]
    | ok plain =>
      have shut : offer s moves order plan plain () = none := by
        rcases gate with preserve | ⟨p, q, ⟨ids, left⟩, ⟨jds, right⟩, same⟩
        · simp [offer, preserve]
        · simp only [GraphState.planBatch, hp, bind, Except.bind, hf, Except.ok.injEq] at left right
          subst plain
          by_cases preserve : order = .preserve
          · simp [offer, preserve]
          · simp [offer, preserve, right, GraphState.together, same]
      cases hc : s.checkBatch moves order plain with
      | error e => simp [batch, hp, hf, hc, tagged, preferRequests, shut, bind, Except.bind, Except.map]
      | ok out =>
        by_cases full : out.layout.strength = .allOutcomes <;>
          simp [batch, hp, hf, hc, tagged, preferRequests, full, shut, bind, Except.bind, Except.map]

private theorem winningPlan {s : GraphState} {existing moves rows order flag next}
    (won : batch s existing moves rows order = .ok (flag, next)) :
    ∃ p, s.planBatch s.parts existing moves rows order flag = .ok p ∧
      s.checkBatch moves order p = .ok next := by
  cases hp : s.prepareBatch s.parts existing moves rows order with
  | error why => simp [batch, hp, bind, Except.bind] at won
  | ok plan =>
    cases hf : plan false with
    | error why => simp [batch, hp, hf, bind, Except.bind] at won
    | ok plain =>
      simp only [batch, hp, hf, bind, Except.bind] at won
      have src := origin won
      cases flag with
      | false => exact ⟨plain, by simp [GraphState.planBatch, hp, hf, bind, Except.bind], src⟩
      | true =>
        change offer s moves order plan plain () = some (.ok next) at src
        cases hr : plan true with
        | error why => by_cases h : order = .preserve <;> simp [offer, h, hr] at src
        | ok kept =>
          refine ⟨kept, by simp [GraphState.planBatch, hp, hr, bind, Except.bind], ?_⟩
          by_cases h : order = .preserve
          · simp [offer, h] at src
          · by_cases same : (s.together kept.1).evalOrder == (s.together plain.1).evalOrder <;>
              simp_all [offer]

/-- From an ordinary acceptance, obtain the winning flag and the fixed
verdict *and settled parts* for that flag, even if both candidates were equal. -/
public theorem selected {s : GraphState} {existing moves rows order next}
    (ok : s.apply (.batch moves rows order) existing = .ok next) :
    ∃ flag, batch s existing moves rows order = .ok (flag, next) ∧
      s.batchVerdict existing moves rows order flag = .ok next.layout.strength ∧
      s.FromBatchPlan existing moves rows order flag next.parts := by
  have proj := (batch_erase s existing moves rows order).trans ok
  cases won : batch s existing moves rows order with
  | error e => simp [won, Except.map] at proj
  | ok result =>
    obtain ⟨flag, out⟩ := result
    have eq : out = next := by simpa [won, Except.map] using proj
    subst out
    obtain ⟨⟨parts, ids⟩, planned, checked⟩ := winningPlan won
    refine ⟨flag, rfl, ?_, ?_⟩
    · simp [GraphState.batchVerdict, planned, checked, bind, Except.bind, Except.map]
    · obtain ⟨layout, _, same, _⟩ := GraphState.checkBatch_checked checked
      exact ⟨ids, by simpa [same] using planned⟩

end EsmSplit.Approaches.Operations.BatchSelectionTest

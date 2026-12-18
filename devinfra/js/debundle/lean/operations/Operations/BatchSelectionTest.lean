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
  cases first <;> cases h : retry () with
  | none => simp [tagged, preferRequests, h, Except.map, Function.comp_def]
  | some r =>
    cases r <;> simp [tagged, preferRequests, h, Except.map, Function.comp_def] <;>
      repeat' first | split | rfl | contradiction

public theorem allOutcomes_first {ε α} {rank : α → Strength} {combine : ε → ε → ε}
    {x : α} {retry} (full : rank x = .allOutcomes) :
    tagged rank combine (.ok x) retry = .ok (false, x) := by
  simp [tagged, preferRequests, Except.map, Function.comp_def, full]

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
private def offer (s : GraphState) (moves : List MoveOperation) (order : BatchOrder)
    (plan : Bool → Except Refusal Plan) (plain : Plan) (_ : Unit) : Option (Except Refusal GraphState) :=
  if order = .preserve then none else
  match plan true with
  | .error why => some (.error why)
  | .ok kept =>
    if (s.together kept.1).evalOrder == (s.together plain.1).evalOrder then none
    else some (s.checkBatch moves order kept)

public def batch (s : GraphState) (existing : List String) (moves : List MoveOperation)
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

/-- The flag names the fixed batchVerdict that checked this very next state.
This implication does not need candidate inequality or flag uniqueness. -/
public theorem batch_verdict {s : GraphState} {existing moves rows order flag next}
    (won : batch s existing moves rows order = .ok (flag, next)) :
    s.batchVerdict existing moves rows order flag = .ok next.layout.strength := by
  cases hp : s.prepareBatch s.parts existing moves rows order with
  | error why => simp [batch, hp, bind, Except.bind] at won
  | ok plan =>
    cases hf : plan false with
    | error why => simp [batch, hp, hf, bind, Except.bind] at won
    | ok plain =>
      simp only [batch, hp, hf, bind, Except.bind] at won
      have fromFlag := origin won
      cases flag with
      | false =>
        simp at fromFlag
        simp [GraphState.batchVerdict, GraphState.planBatch, hp, hf, fromFlag, bind, Except.bind, Except.map]
      | true =>
        simp only [ite_true] at fromFlag
        unfold offer at fromFlag
        split at fromFlag <;> try contradiction
        split at fromFlag <;> try contradiction
        split at fromFlag <;> try contradiction
        have check := Option.some.inj fromFlag
        simp [GraphState.batchVerdict, GraphState.planBatch, hp, bind, Except.bind, *, Except.map]

end EsmSplit.Approaches.Operations.BatchSelectionTest

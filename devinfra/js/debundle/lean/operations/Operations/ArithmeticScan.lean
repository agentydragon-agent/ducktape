module

public import Operations.ScalarSchedule

@[expose] public section

namespace EsmSplit.Approaches.Operations.ArithmeticScan

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier

/-- Candidate footprint only. A linked address does not prove a normal,
numeric read at a reached cut. Calls, other operators and missing bindings
are barriers, including when the other row has no reads. -/
private def reads (env : Env) : Expr → Option (List Nat)
  | .num _ => some []
  | .var n => return [ScalarSchedule.key (← env.vars.lookup n)]
  | .binary .add l r | .binary .mul l r => return (← reads env l) ++ (← reads env r)
  | _ => none

def footprint : LinkedUnit → Effect
  | (_, .decl kind name rhs, env) => do
    guard (kind != .var)
    let dst := ScalarSchedule.key (← env.vars.lookup name)
    match rhs with
    | .assign (.var name) e =>
      let assigned := ScalarSchedule.key (← env.vars.lookup name)
      return ⟨← reads env e, [assigned, dst]⟩
    | _ => return ⟨← reads env rhs, [dst]⟩
  | _ => none

/-- Dense slots are in actual source order. Compute effects once per row;
the existing index checks occurrence keys and runs the one frontier scan.
This is the order obligation, not a semantic acceptance. -/
def probe (rows : List LinkedUnit) (target : List Nat) : Bool :=
  let index := ScheduleIndex.ofKeys (AlignedScalarRows.ids rows) target
  let effects := rows.toArray.map footprint
  index.validate fun i => (effects[i]?).join

/-- A generated fact (e.g. an initialized numeric cell) is usable only
while no completed row may kill it. A completely unknown row can kill
every fact. Such a prefix needs fresh evidence before reusing a guard. -/
def Live {κ : Type} (gen kill : Nat → κ → Prop) (fact : κ → σ → Prop)
    (done : Nat → Prop) (s : σ) : Prop :=
  ∀ k, (∃ i, done i ∧ gen i k) → (∀ i, done i → ¬kill i k) → fact k s

theorem empty : Live gen kill fact (fun _ => False) s := by
  rintro k ⟨i,h,_⟩
  contradiction

/-- The step required by ProjectedSchedule.Cuts. A row which kills a
fact owes no frame for that fact. A row establishing it owes evidence
on its actual normal successor. -/
theorem step {gen kill : Nat → κ → Prop} {fact : κ → σ → Prop}
    (before : Live gen kill fact E s)
    (establish : ∀ k, gen x k → ¬kill x k → fact k t)
    (frame : ∀ k, ¬kill x k → fact k s → fact k t) :
    Live gen kill fact (SemanticCut.add E x) t := by
  intro k origin intact
  have safe := intact x (.inr rfl)
  obtain ⟨i, old | fresh, makes⟩ := origin
  · exact frame k safe (before k ⟨i,old,makes⟩ (fun j h => intact j (.inl h)))
  · subst i
    exact establish k makes safe

/-- A dependency edge in the *same* plan must force the supplying row
to precede the consumer at every enabled cut. -/
theorem atRead {gen kill : Nat → κ → Prop} {fact : κ → σ → Prop}
    (live : Live gen kill fact E s) (enabled : SemanticCut.Enabled edge E reader)
    (precedes : edge writer reader) (makes : gen writer k) (intact : ∀ i, E i → ¬kill i k) :
    fact k s :=
  live k ⟨writer, enabled.2 writer precedes, makes⟩ intact

end EsmSplit.Approaches.Operations.ArithmeticScan

end

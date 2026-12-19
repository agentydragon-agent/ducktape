module

public import Operations.ConstantCallPlacement
public import Operations.LiteralWriterRoute
public import Operations.ScalarSchedule

@[expose] public section

namespace EsmSplit.Approaches.Operations.ReachedSuffix

open CoreJS CoreJS.LinkedBehavior ConstantCallPlacement ScheduleFrontier

/-- Prefix rows must establish the very state consumed by the local law on
success, for each interpreter's own budget. Low fuel is part of the prefix proof. -/
structure Step (s : State World.probe) (u : LinkedUnit) where
  budget : MachineDeclaration.Budget s u
  write : Write s u budget.next

def step? (s : State World.probe) : (u : LinkedUnit) → Option (Step s u)
  | (i, .decl kind x e, env) => do
    let .isFalse lex := decEq kind .var | none
    let r ← SharedPrefix.resolve? env x e
    let ⟨budget, written⟩ ← MachineDeclaration.lexicalBudget? s i lex r
    return ⟨budget, by
      obtain ⟨v, value, next⟩ := written.2
      rw [next]
      exact .lexical lex r value⟩
  | _ => none

theorem Step.prepend {s u us vs} (h : Step s u) (tail : Runs h.budget.next us vs) :
    Runs s (u :: us) (u :: vs) :=
  ⟨.prepend h.write tail.exchange, fun w d n =>
    MachinePrefix.congrCons u (h.budget.run (n+2) w trivial d) (tail.machine w d n)⟩

abbrev AtCut := ∀ (s : State World.probe) (a b : LinkedUnit), Except String (PLift (Runs s [a,b] [b,a]))

/-- On normalized active rows, consume precisely one final inversion. The
classifier sees the post-prefix state, and the returned witness starts at the original link. -/
def join (atCut : AtCut) (s : State World.probe) :
    (us vs : List LinkedUnit) → Except String (PLift (Runs s us vs))
  | [a,b], [c,d] => do
    let some ⟨hc⟩ := LiteralWriterRoute.matchUnit b c | throw "target is not this swap"
    let some ⟨hd⟩ := LiteralWriterRoute.matchUnit a d | throw "target is not this swap"
    return hc ▸ hd ▸ (← atCut s a b)
  | a :: b :: c :: tail, v :: more => do
    let some ⟨hv⟩ := LiteralWriterRoute.matchUnit a v | throw "different active prefix"
    let some h := step? s a | throw "unsupported active prefix"
    let ⟨rest⟩ ← join atCut h.budget.next (b :: c :: tail) more
    return ⟨hv ▸ h.prepend rest⟩
  | _, _ => throw "missing final inversion"

abbrev Crossing := ∀ {idx : ScheduleIndex} {f : Nat → Effect}, idx.validate f = true →
  ∀ {i j : Nat}, [i,j].Sublist idx.source → idx.rank j < idx.rank i → Independent (f i) (f j)

/-- Locate the two occurrences in the full index, including its inert rows.
Unclassified rows are barriers. Never use an occurrence key as a dense slot. -/
def independent (crossing : Crossing) (idx : ScheduleIndex) (a b : LinkedUnit) (peer call : Effect) :
    Except String (PLift (Independent peer call)) := do
  let i := idx.sourceKeys.toList.idxOf a.id
  let j := idx.sourceKeys.toList.idxOf b.id
  let .isFalse different := decEq j i | throw "same slot"
  let table := fun k => if k = i then peer else if k = j then call else none
  let .isTrue sourceOrder := (inferInstance : Decidable ([i,j].Sublist idx.source)) | throw "absent source crossing"
  let .isTrue inv := (inferInstance : Decidable (idx.rank j < idx.rank i)) | throw "no target inversion"
  let .isTrue ok := decEq (idx.validate table) true | throw "frontier blocked crossing"
  return ⟨by simpa [table, different] using crossing ok sourceOrder inv⟩

end EsmSplit.Approaches.Operations.ReachedSuffix

end

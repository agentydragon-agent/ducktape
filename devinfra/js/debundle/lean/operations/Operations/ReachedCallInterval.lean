module

public import Operations.ReachedPeers
public import Operations.CommonValidator
public import Operations.CallInterval
public import Operations.EarlierMove

@[expose] public section
namespace EsmSplit.Approaches.Operations.ReachedCallInterval

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier ScalarSchedule ReachedPeers

abbrev lookup (a : Array Effect) (i : Nat) := a[i]?.join

/-- Source snapshots and effects are built before scanning. Only crossed rows
need a call law. For uncrossed rows, a successful singleton step suffices. -/
structure Prefix (row : Nat → LinkedUnit) (call : LinkedUnit) (s : State World.probe) (k : Nat) where
  st : Nat → State World.probe
  start : st 0 = s
  effects : Array Effect
  size : effects.size = k
  step : ∀ i, i < k → Reaches (st i) (st (i+1)) (row i)
  pairs : ∀ lo cf, Except String (PLift (∀ i, lo ≤ i → i < k →
    Independent (lookup effects i) cf → Diamond (st i) (row i) call))

def prefix? (row : Nat → LinkedUnit) (call : LinkedUnit) (s : State World.probe) :
    (k : Nat) → Option (Prefix row call s k)
  | 0 => some ⟨fun _ => s, rfl, #[], rfl, by omega, fun _ _ => .ok ⟨by omega⟩⟩
  | k+1 => do
    let p ← prefix? row call s k
    let f ← frame? (p.st k) call (row k)
    let st := fun i => if i ≤ k then p.st i else f.next
    have prior (i) (lt : i < k) : lookup (p.effects.push f.fx) i = lookup p.effects i := by
      simp [lookup, Array.getElem?_push, p.size, lt, Nat.ne_of_lt lt]
    have last : lookup (p.effects.push f.fx) k = f.fx := by
      exact (congrArg (lookup (p.effects.push f.fx)) p.size.symm).trans (by simp [lookup])
    return (by
      refine ⟨st, by simp [st,p.start], p.effects.push f.fx, by simp [p.size], ?_, ?_⟩
      · intro i hi
        by_cases eq : i = k
        · subst i; simpa [st, show ¬ k+1 ≤ k by omega] using f.reached
        · have lt : i < k := by omega
          simpa [st, Nat.le_of_lt lt, Nat.succ_le_of_lt lt] using p.step i lt
      · intro lo cf
        exact (do
          let ⟨laws⟩ ← p.pairs lo cf
          if low : lo ≤ k then
            let ⟨law⟩ ← f.cross cf
            return ⟨by
              intro i l hi ind
              by_cases eq : i = k
              · subst i; rw [last] at ind; simpa [st] using law ind
              · have lt : i < k := by omega
                rw [prior i lt] at ind
                simpa [st,Nat.le_of_lt lt] using laws i l lt ind⟩
          else return ⟨by intro i l hi; omega⟩))

def callSlot? (pair : CheckedProbePair p q) : Option Nat :=
  (slots pair).source.find? fun i => match (unitAt pair i).stmt with
    | .decl .const _ (.call (.var _) []) => true
    | _ => false

def hasCall (pair : CheckedProbePair p q) : Bool := (callSlot? pair).isSome

def barrier (pair : CheckedProbePair p q) (why : String) : CommonValidator.Summary pair :=
  ⟨fun _ => none, fun _ => .error why⟩

/-- Use the source slot already identified by the integrated recognizer.
The successful plan still has to identify that same moved occurrence. -/
def prepareAt (pair : CheckedProbePair p q) (c : Nat) : CommonValidator.Summary pair := Id.run do
  unless c < (slots pair).sourceKeys.size do return barrier pair "source slot out of bounds"
  let row := unitAt pair
  let some pre := prefix? row (row c) pair.before.ready c | return barrier pair "unsupported source prefix"
  let some call := call? (pre.st c) (row c) | return barrier pair "unsupported source call"
  let fx := fun i => if i = c then call.fx else lookup pre.effects i
  return ⟨fx, fun h => do
    let some move := EarlierMove.check? (slots pair) h.ok | throw "not one earlier move"
    let .isTrue moved := decEq move.moved c | throw "different moved occurrence"
    have shape : CallInterval.Shape h.plan move.lo c := CallInterval.ofDense rfl
      (moved ▸ move.bound) (fun lt hj inv => by
        obtain ⟨m,l⟩ := (move.inversion lt hj).mp inv
        exact ⟨m.trans moved,l⟩) (fun _ _ lt le => ⟨lt,.inl le⟩)
    let ⟨laws⟩ ← pre.pairs move.lo call.fx
    let steps (m : Bool) (w : World) (d : Display) (n : Nat) :
        CallInterval.Steps h.plan move.lo c row (Engine m n) (linkState w d pair.before.ready) := {
      R := fun k t => t = linkState w d (pre.st k)
      start := fun _ => by rw [pre.start]
      advance := by
        intro k _ lt _ t u reached hit
        subst t
        exact pre.step k (by omega) m w d n u hit
      pair := by
        intro k low lt _ ind _ _ t reached
        subst t
        change Independent (fx k) (fx c) at ind
        simp only [fx, ite_eq_left rfl, ite_eq_right (Nat.ne_of_lt lt)] at ind
        exact laws k low lt ind m w d n }
    return ⟨⟨fun w d n => ⟨CallInterval.cuts shape (steps false w d n)⟩,
      fun w d n => ⟨CallInterval.cuts shape (steps true w d n)⟩⟩⟩⟩

def prepare (pair : CheckedProbePair p q) : CommonValidator.Summary pair :=
  match callSlot? pair with
  | some c => prepareAt pair c
  | none => barrier pair "missing source call"

end EsmSplit.Approaches.Operations.ReachedCallInterval
end

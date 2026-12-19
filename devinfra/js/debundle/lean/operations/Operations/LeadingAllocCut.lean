module

public import Operations.CommonArithmetic
public import Operations.ReachedCallEffects

public section

namespace EsmSplit.Approaches.Operations.LeadingAllocCut

open CoreJS CoreJS.LinkedBehavior CommonValidator ScalarSchedule ScheduleFrontier

/-- The two checks have the same row, state, world and fuel indices.
A missing budget or a refused local law cannot produce cuts. -/
structure Kernels where
  eval? (ready : State World.probe) (a b : LinkedUnit) : Option (PLift (∀ w d n,
    runUnits n [a,b] (linkState w d ready) = runUnits n [b,a] (linkState w d ready)))
  machine? (ready : State World.probe) (a b : LinkedUnit) : Option (PLift (∀ w d n,
    Machine.runUnits n [a,b] (linkState w d ready) = Machine.runUnits n [b,a] (linkState w d ready)))

private inductive Kind where | scalar | fresh
  deriving DecidableEq

private def binding? (s : State World.probe) (u : LinkedUnit) : Option (Kind × Addr) := do
  let .decl .const x e := u.stmt | none
  let dst ← u.env.vars.lookup x
  let some ⟨none,false⟩ := s.cellAt dst | none
  let k ← match e with
    | .num _ => some Kind.scalar
    | .arr [.num _] => some .fresh
    | .obj [.init (.str key) (.num _)] =>
      if key.toString? == some "id" then some .fresh else none
    | _ => none
  return (k,dst)

def effects (a b : Addr) : Nat → Effect
  | 0 => ReachedCallEffects.effect [a] [a]
  | 1 => ReachedCallEffects.effect [b] [b]
  | _ => none

variable {p q : Program} {links : CheckedProbePair p q}

/-- At a cut with both leading slots enabled the state is still the linked
ready state. Any later slot has barrier predecessors, including slot 0. -/
private noncomputable def atReady {a b : Addr} (h : GuardedPlan.Witness links (effects a b))
    (run : List LinkedUnit → M w Unit) (s : State w)
    (swap : run [unitAt links 0, unitAt links 1] s = run [unitAt links 1, unitAt links 0] s) :
    ProjectedSchedule.Cuts h.plan (unitAt links) run s := by
  apply ArithmeticCuts.cuts h.ok _ _ _ (fun E t => E 0 ∨ E 1 ∨ t = s) (.inr (.inr rfl))
  · intro i _ E t u _ en _ _; match i with
    | 0 => exact .inl (.inr rfl)
    | 1 => exact .inr (.inl (.inr rfl))
    | k+2 =>
      refine .inl (.inl (en.2 0 ⟨by omega, .inr ?_⟩))
      rintro ⟨_,_,_,bad,_⟩; contradiction
  · intro i _ j _ lt _ ind E t _ ei ej live
    have bound : j < 2 := by
      obtain ⟨_,_,_,hit,_⟩ := ind
      cases j with
      | zero => decide
      | succ j => cases j <;> first | decide | contradiction
    have : i = 0 := by omega
    have : j = 1 := by omega
    subst i j
    exact ((live.resolve_left ei.1).resolve_left ej.1).symm ▸ swap

theorem cutsOf {a b : Addr} (h : GuardedPlan.Witness links (effects a b))
    (eval : ∀ w d n, runUnits n [unitAt links 0, unitAt links 1] (linkState w d links.before.ready) =
      runUnits n [unitAt links 1, unitAt links 0] (linkState w d links.before.ready))
    (machine : ∀ w d n, Machine.runUnits n [unitAt links 0, unitAt links 1] (linkState w d links.before.ready) =
      Machine.runUnits n [unitAt links 1, unitAt links 0] (linkState w d links.before.ready)) : Cuts h :=
  ⟨fun w d n => ⟨atReady h _ _ (eval w d n)⟩, fun w d n => ⟨atReady h _ _ (machine w d n)⟩⟩

/-- Select a view before scanning. Only the two named source slots can be
independent; the scan must still accept the entire aligned permutation.
The runner continuations do not participate in selection. -/
def summary? (kernels : Kernels) (prep : PreparedSlots links) : Option (Summary links) := do
  guard (prep.index.target.take 2 == [1,0])
  let first := slotRow prep 0
  let second := slotRow prep 1
  let (k,a) ← binding? links.before.ready first
  let (l,b) ← binding? links.before.ready second
  guard (k != l && a != b && first.id != second.id)
  return { effect := effects a b
           finish := fun h => do
             let some ⟨ev⟩ := kernels.eval? links.before.ready first second | throw "missing evaluator allocation swap"
             let some ⟨ma⟩ := kernels.machine? links.before.ready first second | throw "missing machine allocation swap"
             return ⟨cutsOf h (by simpa only [first, second, slotRow_eq] using ev)
               (by simpa only [first, second, slotRow_eq] using ma)⟩ }

end EsmSplit.Approaches.Operations.LeadingAllocCut

end

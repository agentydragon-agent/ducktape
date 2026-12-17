module

public import Operations.LinkedPivotPlacement
public import Operations.SeedReadPivot

public section

namespace EsmSplit.Approaches.Operations.MixedSeedPivot

open CoreJS CoreJS.LinkedBehavior
open SeedReadPivot (reached)

/-- Retain the resolution of every read, the hoisted isolation window, and the
budget of the RegExp declaration at the state reached by the numeric write. -/
inductive Rows (s : State World.probe) : List LinkedUnit → List LinkedUnit → Prop where
  | swap {seed id : Nat} {writer env : Env} {x name : Name} {v : Float} {data : RegExpData}
      {c : Addr} {b : Binding} {first : LinkedUnit} {rest vs : List LinkedUnit}
      (write : writer.vars.lookup x = some c) (cell : s.cellAt c = some b)
      (reads : ∀ u ∈ first :: rest, MachineMixedReads.Reads c u)
      (away : c.region ≠ id+1)
      (owned : localPivotOk (id,.decl .const name (.regexp data),env) = true)
      (frame : CheckedPivot s [(seed,.decl .const x (.num v),writer)] (first :: rest)
        (id,.decl .const name (.regexp data),env))
      (budget : MachineDeclaration.Budget (reached s c v) (id,.decl .const name (.regexp data),env))
      (target : MachineExchange.Ordered
        ((seed,.decl .const x (.num v),writer) :: (id,.decl .const name (.regexp data),env) :: first :: rest) vs) :
      Rows s ((seed,.decl .const x (.num v),writer) :: (first :: rest) ++ [(id,.decl .const name (.regexp data),env)]) vs

structure Checked (pair : CheckedProbePair p q) : Prop where
  initial : pair.before.ready = pair.after.ready
  exports : SameExports p q
  rows : Rows pair.before.ready (unitsOf pair.before.linked) (unitsOf pair.after.linked)

private def rows? (s : State World.probe) (incoming : Thunk (Option (IncomingRegions s))) :
    (us vs : List LinkedUnit) → Option (PLift (Rows s us vs))
  | [(seed,.decl .const x (.num v),writer),first,middle,last,(id,.decl .const name (.regexp data),env)], vs => do
    let a : LinkedUnit := (seed,.decl .const x (.num v),writer)
    let p : LinkedUnit := (id,.decl .const name (.regexp data),env)
    let rs := [first,middle,last]
    let ⟨c, write⟩ ← (writer.vars.lookup x).attach
    let ⟨_, cell⟩ ← (s.cellAt c).attach
    let ⟨reads⟩ ← LinkedPivotPlacement.readers? c rs
    if away : c.region ≠ id+1 then
      if owned : localPivotOk p then
        let ⟨frame⟩ ← (checkPivot s incoming [.ofUnit a] (rs.map PreparedUnit.ofUnit) p).toOption
        let budget ← MachineDeclaration.literalObject? (reached s c v) p
        let ⟨target⟩ ← (MachineExchange.checkOrdered (a :: p :: rs) vs).toOption
        return ⟨.swap write cell reads away owned frame budget target⟩
      else none
    else none
  | _, _ => none

def check? (work : MachineFamily.Prepared p q) (steps : Option (List Nat))
    (incoming : Thunk (Option (IncomingRegions work.pair.before.ready))) :
    Option (PLift (Checked work.pair)) := do
  guard (steps == some [3,2,1])
  let ⟨initial⟩ ← work.initial
  let ⟨rows⟩ ← rows? work.pair.before.ready incoming work.rows.before.full work.rows.after.full
  if exports : exportsMatchFrom work.pair.before work.pair.after then
    return ⟨initial, work.pair.sameExports exports,
      work.rows.before.all_eq.symm ▸ work.rows.after.all_eq.symm ▸ rows⟩
  else none

theorem Rows.machine (h : Rows s us vs) : MachineFamily.PrefixRuns (fun _ => True) s us vs := by
  cases h with
  | @swap seed id writer env x name v data c b first rest vs write cell reads away owned frame budget target =>
    intro w _ d n
    apply Eq.trans _ (congrFun (target.runs w n) _)
    let mid := linkState w d (reached s c v)
    conv_rhs => rw [← List.append_nil (first :: rest)]
    apply MachineMixedReads.crossLocal (n+2) [(seed,.decl .const x (.num v),writer)] []
      (reads first List.mem_cons_self) (fun u hu => reads u (List.mem_cons_of_mem _ hu)) (reached := mid)
    · intro t ran
      have put := SharedPrefix.literalWrite (s := linkState w d s) (id := seed) (kind := .const)
        (e := .num v) (by decide) write rfl n
      change ((CoreJS.inRegion seed (Machine.execStmt (n+2) writer (.decl .const x (.num v))) >>=
        fun _ => pure ()) (linkState w d s)) = .ok () t at ran
      rw [M.bind_apply, put] at ran
      by_cases low : n < 2 <;> simp only [low, ↓reduceIte] at ran <;> cases ran
      rfl
    · refine ⟨.num v, b.mutable, ?_⟩
      change (s.assign c (.num v)).cellAt c = _
      rw [State.cellAt_assign_self, cell]
      rfl
    · exact away
    · exact MachineRegion.declaration (.regexp data) (localPivotOk_decl owned).2.1 .const (n+2)
    · intro _
      have ran := budget.run (n+2) w trivial d
      split at ran
      · exact Or.inl ran
      · exact Or.inr ⟨_, _, ran⟩

end EsmSplit.Approaches.Operations.MixedSeedPivot
end

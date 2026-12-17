module

public import Operations.LinkedPivotPlacement
public import Operations.LinkedPivotRead
public import Operations.MachineSchedule
public import EsmSplit.CoreJS.CellAssignment

public section

namespace EsmSplit.Approaches.Operations.SeedReadPivot

open CoreJS CoreJS.LinkedBehavior

abbrev reached (s : State World.probe) (c : Addr) (v : Float) : State World.probe :=
  {s.assign c (.num v) with region := 0}

/-- The three full installed rows, including the scopes used by the seed and
read. The certificate retains the budget computed at the initialized seed. -/
inductive Rows (s : State World.probe) : List LinkedUnit → List LinkedUnit → Prop where
  | swap {seed peer id : Nat} {writer reader env : Env} {x y name : Name} {v : Float}
      {c : Addr} {b : Binding} {kind : DeclKind} {e : Expr} {vs : List LinkedUnit}
      (write : writer.vars.lookup x = some c) (read : reader.vars.lookup y = some c)
      (cell : s.cellAt c = some b)
      (owned : localPivotOk (id, .decl kind name e, env) = true)
      (frame : CheckedPivot s [(seed, .decl .const x (.num v), writer)] [(peer, .expr (.var y), reader)]
        (id, .decl kind name e, env))
      (budget : MachineDeclaration.Budget (reached s c v) (id, .decl kind name e, env))
      (operand : ∀ w, MachineRegion.Operand w (id+1) (fun _ => False) env e)
      (target : MachineExchange.Ordered [(seed, .decl .const x (.num v), writer),
        (id, .decl kind name e, env), (peer, .expr (.var y), reader)] vs) :
      Rows s [(seed, .decl .const x (.num v), writer), (peer, .expr (.var y), reader),
        (id, .decl kind name e, env)] vs

structure Checked (pair : CheckedProbePair p q) : Prop where
  initial : pair.before.ready = pair.after.ready
  exports : SameExports p q
  rows : Rows pair.before.ready (unitsOf pair.before.linked) (unitsOf pair.after.linked)

/-- Only the already-accepted base class with a fixed name, empty
constructor, and one static numeric field enters the singleton route. -/
private def singletonKind : DeclKind → Name → Expr → Bool
  | .const, _, .regexp _ => true
  | .let_, x, .cls (.fixed label) false (.mk (.fixed ctor) .classCtor false [] [] none)
      [.field true (.str _) (.num _)] => x == label && ctor == label
  | _, _, _ => false

private def rows? (s : State World.probe) (incoming : Thunk (Option (IncomingRegions s))) :
    (us vs : List LinkedUnit) → Option (PLift (Rows s us vs))
  | [(seed, .decl .const x (.num v), writer), (peer, .expr (.var y), reader),
      (id, .decl kind name e, env)], vs => do
    guard (singletonKind kind name e)
    let a : LinkedUnit := (seed, .decl .const x (.num v), writer)
    let b : LinkedUnit := (peer, .expr (.var y), reader)
    let p : LinkedUnit := (id, .decl kind name e, env)
    let ⟨c, write⟩ ← (writer.vars.lookup x).attach
    if read : reader.vars.lookup y = some c then
      let ⟨_, cell⟩ ← (s.cellAt c).attach
      if owned : localPivotOk p then
        let ⟨frame⟩ ← (checkPivot s incoming [.ofUnit a] [.ofUnit b] p).toOption
        let ⟨budget, operand⟩ ← LinkedPivotPlacement.allocation? (reached s c v) id env name kind e
        let ⟨target⟩ ← (MachineExchange.checkOrdered [a,p,b] vs).toOption
        return ⟨.swap write read cell owned frame budget operand target⟩
      else none
    else none
  | _, _ => none

/-- Keep the published script and its prior exact refusal. The caller still
checks whether initializer swaps are allowed and whether a throw advances. -/
def check? (work : MachineFamily.Prepared p q) (steps : Option (List Nat))
    (incoming : Thunk (Option (IncomingRegions work.pair.before.ready))) :
    Option (PLift (Checked work.pair)) := do
  guard (steps == some [1])
  let ⟨initial⟩ ← work.initial
  let ⟨rows⟩ ← rows? work.pair.before.ready incoming work.rows.before.full work.rows.after.full
  if exports : exportsMatchFrom work.pair.before work.pair.after then
    return ⟨initial, work.pair.sameExports exports,
      work.rows.before.all_eq.symm ▸ work.rows.after.all_eq.symm ▸ rows⟩
  else none

/-- Use the seed write to identify the reached machine state; all statements
get the same bound. Only the supplied two installed lists are related. -/
theorem Rows.machine (h : Rows s us vs) : MachineFamily.PrefixRuns (fun _ => True) s us vs := by
  cases h with
  | @swap seed peer id writer reader env x y name v c b kind e vs write read cell owned frame budget operand target =>
    intro w _ d n
    apply Eq.trans _ (congrFun (target.runs w n) _)
    have live : (reached s c v).cellAt c = some ⟨some (.num v), b.mutable⟩ := by
      change (s.assign c (.num v)).cellAt c = _
      rw [State.cellAt_assign_self, cell]
      rfl
    apply LinkedPivotRead.cross (worlds := fun _ => True) trivial d owned frame budget
      (operand w) read live (n+2) _ []
    intro mid run
    have put := SharedPrefix.literalWrite (s := linkState w d s) (id := seed) (kind := .const)
      (e := .num v) (by decide) write rfl n
    change ((CoreJS.inRegion seed (Machine.execStmt (n+2) writer (.decl .const x (.num v))) >>=
      fun _ => pure ()) (linkState w d s)) = .ok () mid at run
    rw [M.bind_apply, put] at run
    by_cases low : n < 2 <;> simp only [low, ↓reduceIte] at run <;> cases run
    rfl

end EsmSplit.Approaches.Operations.SeedReadPivot
end

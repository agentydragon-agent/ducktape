module

public import Operations.ScalarFrames
public import Operations.SemanticCut

@[expose] public section

namespace EsmSplit.Approaches.Operations.MixedLiteral

open CoreJS ScalarFrames

/-- A single-cell update at a reached cut. The bound and written value stay fixed
whenever the full bindings at the declared input addresses are unchanged. -/
structure Step (run : List LinkedUnit → M w Unit) (s : State w) (u : LinkedUnit)
    (n : Nat) where
  inputs : Addr → Prop
  dest : Addr
  value : Val
  cost : Nat
  replay : ∀ t, CellsAgree inputs t s → run [u] t =
    if n < cost then .fuel else .ok () {t.assign dest value with region := 0}

private theorem swap {a b : LinkedUnit} {s : State w} (x : Write a)
    (run : List LinkedUnit → M w Unit)
    (append : ∀ us vs, run (us ++ vs) = (run us >>= fun _ => run vs))
    {n : Nat} (cost : Nat) (y : Step run s b n)
    (offInputs : ¬y.inputs x.cell) (apart : x.cell ≠ y.dest)
    (literal : ∀ t, run [a] t = if n < cost then .fuel
      else .ok () {t.assign x.cell x.value with region := 0}) :
    run [a,b] s = run [b,a] s := by
  have kept : CellsAgree y.inputs {s.assign x.cell x.value with region := 0} s :=
    fun c hc => s.cellAt_assign_other _ _ _ (fun eq => offInputs (eq ▸ hc))
  have same :
      {({s.assign x.cell x.value with region := 0}).assign y.dest y.value with region := 0} =
      {({s.assign y.dest y.value with region := 0}).assign x.cell x.value with region := 0} := by
    simpa only [State.assign] using congrArg (fun t : State w => {t with region := 0})
      (s.assign_comm x.cell y.dest x.value y.value apart)
  change run ([a] ++ [b]) s = run ([b] ++ [a]) s
  rw [append, append [b], M.bind_apply, M.bind_apply]
  by_cases low : n < cost <;> by_cases short : n < y.cost <;>
    simp only [literal, y.replay s (.refl _ _), y.replay _ kept, low, short, ↓reduceIte, same]

/-- Compare complete results at the original per-row bound. -/
theorem evaluator (x : Write a) (y : Step (runUnits n) s b n)
    (offInputs : ¬y.inputs x.cell) (apart : x.cell ≠ y.dest) :
    runUnits n [a,b] s = runUnits n [b,a] s :=
  swap x (runUnits n) (OrderedRows.append _ (execStmt n) (fun _ _ => rfl) rfl) 2
    y offInputs apart (x.evalStep _ n)

theorem machine (x : Write a) (y : Step (Machine.runUnits n) s b n)
    (offInputs : ¬y.inputs x.cell) (apart : x.cell ≠ y.dest) :
    Machine.runUnits n [a,b] s = Machine.runUnits n [b,a] s :=
  swap x (Machine.runUnits n) (OrderedRows.append _ (Machine.execStmt n) (fun _ _ => rfl) rfl) 4
    y offInputs apart (x.machineStep _ n)

theorem evaluatorAt (x : Write a) (pre tail : List LinkedUnit)
    (guard : ∀ t, runUnits n pre s = .ok () t →
      ∃ y : Step (runUnits n) t b n, ¬y.inputs x.cell ∧ x.cell ≠ y.dest) :
    runUnits n (pre ++ a :: b :: tail) s = runUnits n (pre ++ b :: a :: tail) s := by
  apply SemanticCut.exchange _ (OrderedRows.append _ (execStmt n) (fun _ _ => rfl) rfl)
  intro t h
  obtain ⟨y, free, apart⟩ := guard t h
  exact evaluator x y free apart

theorem machineAt (x : Write a) (pre tail : List LinkedUnit)
    (guard : ∀ t, Machine.runUnits n pre s = .ok () t →
      ∃ y : Step (Machine.runUnits n) t b n, ¬y.inputs x.cell ∧ x.cell ≠ y.dest) :
    Machine.runUnits n (pre ++ a :: b :: tail) s = Machine.runUnits n (pre ++ b :: a :: tail) s := by
  apply SemanticCut.exchange _ (OrderedRows.append _ (Machine.execStmt n) (fun _ _ => rfl) rfl)
  intro t h
  obtain ⟨y, free, apart⟩ := guard t h
  exact machine x y free apart

/-- The assignment reads the source value and checks that the destination is writable. -/
structure Copy (s : State w) (env : Env) (name seed : Name) where
  src : Addr
  dst : Addr
  value : Val
  source : env.vars.lookup seed = some src
  target : env.vars.lookup name = some dst
  live : ∃ mutable, s.cellAt src = some ⟨some value, mutable⟩
  writable : ∃ old, s.cellAt dst = some ⟨some old, true⟩

namespace Copy

variable (c : Copy s env name seed)

def inputs (a : Addr) : Prop := a = c.src ∨ a = c.dst

private theorem read (agree : CellsAgree c.inputs t s) (id : Nat) :
    readVar env seed {t with region := id+1} = .ok c.value {t with region := id+1} := by
  obtain ⟨flag, h⟩ := c.live
  have stored : ({t with region := id+1} : State _).cellAt c.src = some ⟨some c.value, flag⟩ :=
    (agree c.src (.inl rfl)).trans h
  simp only [readVar, c.source, M.bind_apply, getState, stored]
  rfl

private theorem targetLive (agree : CellsAgree c.inputs t s) :
    ∃ old, t.cellAt c.dst = some ⟨some old, true⟩ := by
  obtain ⟨old, found⟩ := c.writable
  exact ⟨old, (agree c.dst (.inr rfl)).trans found⟩

abbrev row (id : Nat) (env : Env) (name seed : Name) : LinkedUnit :=
  (id, .decl .var name (.var seed), env)

def evalStep (id n : Nat) : Step (runUnits n) s (row id env name seed) n where
  inputs := c.inputs
  dest := c.dst
  value := c.value
  cost := 2
  replay := by
    intro t agree
    obtain ⟨old, live⟩ := c.targetLive agree
    match n with
    | 0 | 1 => rfl
    | k+2 =>
      let start := {t with region := id+1}
      have readOK : evalExpr (k+1) env (.var seed) start = .ok c.value start := c.read agree id
      have writeOK := SharedPrefix.writeLive c.target (s := start) (by exact live) c.value
      have step : execStmt (k+2) env (.decl .var name (.var seed)) start =
          .ok .normal (start.assign c.dst c.value) := by
        simp only [execStmt, M.bind_apply, readOK, writeOK]
        rfl
      dsimp only [start] at step
      simp only [runUnits, runUnit, M.bind_apply, inRegion_result, step]
      rfl

def machineStep (id n : Nat) : Step (Machine.runUnits n) s (row id env name seed) n where
  inputs := c.inputs
  dest := c.dst
  value := c.value
  cost := 4
  replay := by
    intro t agree
    have step := (MachineProjection.Reads.named (c.read agree id)).declarationBudget
      (kind := .var) c.target (fun _ => c.targetLive agree) n
    by_cases short : n < 4 <;>
      simp only [Machine.runUnits, M.bind_apply, step, show (1 : Nat) + 3 = 4 by rfl, short, ↓reduceIte]
    rfl

end Copy

end EsmSplit.Approaches.Operations.MixedLiteral

end

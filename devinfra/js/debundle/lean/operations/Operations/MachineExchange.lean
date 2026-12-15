module

public import Operations.OrderedMachine
public import EsmSplit.CoreJS.CellFootprint
public import EsmSplit.CoreJS.ExactProjectedSwap
public import EsmSplit.CoreJS.LinkedPivotCheck

public section

namespace EsmSplit.Approaches.Operations.MachineExchange

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine

variable {w : World}

theorem append (fuel : Nat) (pre tail : List LinkedUnit) :
    (Machine.runUnits true fuel (pre ++ tail) : M w Unit) =
      (Machine.runUnits true fuel pre >>= fun _ => Machine.runUnits true fuel tail) := by
  induction pre with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.cons_append, Machine.runUnits, ih, bind_assoc]

/-- The unit always initializes a single cell. In particular, it cannot
invoke code, enqueue a job or inspect an earlier suspended activation. -/
structure Write (u : LinkedUnit) where
  cell : Addr
  value : Val
  step : ∀ (w : World) n (s : State w),
    inRegion u.id (Machine.execStmt true (n+8) u.env u.stmt) s =
      .ok .normal {s.assign cell value with region := 0}

private def write? : (u : LinkedUnit) → Option (Write u)
  | (id, .decl kind x e, env) => do
    if lexical : kind ≠ .var then
      match lit : e.literalValue?, dest : env.vars.lookup x with
      | some v, some a =>
        return ⟨a, v, by
          intro w n s
          simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env, OrderedMachine.literal lit]
          cases kind with
          | var => contradiction
          | let_ | «const» =>
            change inRegion id ((Next.over [] <$> guarded (do initVar env x v; give (.flow .normal))) >>=
              Machine.run true (n+5) >>= Ret.flow?) s = _
            simp only [initVar, dest]
            rfl⟩
      | _, _ => none
    else none
  | _ => none

/-- A declaration that copies one already initialized lexical cell into
another. Its step is conditional on the source cell being live at the
reached state; unlike `Write`, it is not a total operation on arbitrary
machine states. -/
private structure AliasRead (u : LinkedUnit) where
  cell : Addr
  source : Addr
  step : ∀ (w : World) n (s : State w) v,
    (s.cellAt source).bind Binding.value = some v →
    inRegion u.id (Machine.execStmt true (n+8) u.env u.stmt) s =
      .ok .normal {s.assign cell v with region := 0}

private theorem aliasStep {id kind x source : Name} {env : Env} {dest src : Addr}
    (lexical : kind ≠ .var) (destLookup : env.vars.lookup x = some dest)
    (sourceLookup : env.vars.lookup source = some src) (n : Nat) (s : State w) (v : Val)
    (initialized : (s.cellAt src).bind Binding.value = some v) :
    inRegion id (Machine.execStmt true (n+8) env (.decl kind x (.var source))) s =
      .ok .normal {s.assign dest v with region := 0} := by
  have runVar (t : State w) (live : (t.cellAt src).bind Binding.value = some v) :
      (Machine.run true (n+7) (.expr env (.var source), [.declStmt env kind x]) : M w Ret) t =
        (Machine.run true (n+6) (.ret (.val v), [.declStmt env kind x]) : M w Ret) t := by
    have lookup :
        (Machine.run true (n+7) (.expr env (.var source), [.declStmt env kind x]) : M w Ret) =
          (Next.over [.declStmt env kind x] <$> guarded (do give (.val (← readVar env source))) >>= Machine.run true (n+6)) := rfl
    rw [lookup]
    simp [readVar, sourceLookup, live, guarded, attempt, give, Next.over]
  have execAt (t : State w) (live : (t.cellAt src).bind Binding.value = some v) :
      (Machine.execStmt true (n+8) env (.decl kind x (.var source)) : M w Flow) t =
        (((Next.over [] <$> guarded (do
          if kind == .var then writeVar env x v else initVar env x v
          give (.flow .normal))) >>=
          Machine.run true (n+5) >>= Ret.flow?) t) := by
    unfold Machine.execStmt
    change ((Machine.run true (n+7) (.expr env (.var source), [.declStmt env kind x]) : M w Ret) >>= Ret.flow?) t = _
    rw [runVar t live]
    rfl
  unfold inRegion
  simp only [M.bind_apply, modifyState]
  have live : (({s with region := id + 1} : State w).cellAt src).bind Binding.value = some v := by
    simpa [State.cellAt] using initialized
  rw [execAt _ live]
  cases kind with
  | var => exact (lexical rfl).elim
  | let_ | «const» =>
    simp only [initVar, destLookup]
    rfl

private def aliasRead? : (u : LinkedUnit) → Option (AliasRead u)
  | (id, .decl kind x (.var source), env) => do
    if lexical : kind ≠ .var then
      match destLookup : env.vars.lookup x, sourceLookup : env.vars.lookup source with
      | some dest, some src =>
        return ⟨dest, src, by
          intro w n s v initialized
          exact aliasStep lexical destLookup sourceLookup n s v initialized⟩
      | _, _ => none
    else none
  | _ => none

/-- Continue equivalent computations after their reached states agree.
This is intentionally pointwise: a conditional operation does not furnish a
universal equality of the underlying monads. -/
theorem bindAt {α β : Type} {m m' : M w α} {f g : α → M w β} (s : State w)
    (same : m s = m' s)
    (continue : ∀ a t, m s = .ok a t → f a t = g a t) :
    (m >>= f) s = (m' >>= g) s := by
  simp only [M.bind_apply]
  cases h : m s with
  | ok a t =>
    have h' : m' s = .ok a t := by rw [← same, h]
    rw [h, h']
    exact continue a t h
  | throw v t =>
    have h' : m' s = .throw v t := by rw [← same, h]
    rw [h, h']
    rfl
  | unknown why t =>
    have h' : m' s = .unknown why t := by rw [← same, h]
    rw [h, h']
    rfl
  | fuel =>
    have h' : m' s = .fuel := by rw [← same, h]
    rw [h, h']
    rfl
  | violated promise =>
    have h' : m' s = .violated promise := by rw [← same, h]
    rw [h, h']
    rfl

private theorem commuteAliasAt {a b : LinkedUnit} (x : AliasRead a) (y : Write b)
    (destDifferent : x.cell ≠ y.cell) (sourceDifferent : x.source ≠ y.cell)
    (n : Nat) (s : State w) (v : Val)
    (initialized : (s.cellAt x.source).bind Binding.value = some v) :
    (Machine.runUnits true (n+8) [a, b] : M w Unit) s =
      Machine.runUnits true (n+8) [b, a] s := by
  have one := x.step w n s v initialized
  have two := y.step w n s
  have twoAfter := y.step w n {s.assign x.cell v with region := 0}
  have liveAfter : (({s.assign y.cell y.value with region := 0} : State w).cellAt x.source).bind Binding.value =
      some v := by
    change (s.assign y.cell y.value).cellAt x.source |>.bind Binding.value = some v
    rw [State.cellAt_assign_other _ _ _ _ sourceDifferent]
    exact initialized
  have oneAfter := x.step w n {s.assign y.cell y.value with region := 0} v liveAfter
  obtain ⟨i, stmtA, envA⟩ := a
  obtain ⟨j, stmtB, envB⟩ := b
  simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at one two twoAfter oneAfter
  have states :
      {({s.assign x.cell v with region := 0}).assign y.cell y.value with region := 0} =
        {({s.assign y.cell y.value with region := 0}).assign x.cell v with region := 0} := by
    simpa only [State.assign] using
      congrArg (fun t : State w => {t with region := 0})
        (s.assign_comm x.cell y.cell v y.value destDifferent)
  simp only [Machine.runUnits, M.bind_apply, one, two, twoAfter, oneAfter]
  rw [states]

/-- Check one adjacent alias/literal exchange from a single reached state.
Only the common prefix is executed here. A failed or non-normal prefix, an
uninitialized source, a different capture, an interfering write or any
multi-swap script yields no proof. -/
def checkReached? (us vs : List LinkedUnit) (n : Nat) (initial : State w) :
    Option (PLift ((Machine.runUnits true (n+8) us : M w Unit) initial =
      (Machine.runUnits true (n+8) vs : M w Unit) initial)) := do
  let script ← ExactProjectedSwap.exchanges (us.map (·.id)) 0 (vs.map (·.id))
  let [index] := script | none
  match sourceSplit : us.drop index, targetSplit : vs.drop index with
  | a :: b :: tail, b' :: a' :: tail' => do
    let ⟨prefixSame⟩ ← sameUnits? (us.take index) (vs.take index)
    let ⟨pairSame⟩ ← sameUnits? [b, a] [b', a']
    let ⟨tailSame⟩ ← sameUnits? tail tail'
    if prefixOK : OrderedMachine.compatible (us.take index) (vs.take index) then
      if pairOK : OrderedMachine.compatible [b, a] [b', a'] then
        if tailOK : OrderedMachine.compatible tail tail' then
          let some alias := aliasRead? a | none
          let some literal := write? b | none
          if destDifferent : alias.cell ≠ literal.cell then
            if sourceDifferent : alias.source ≠ literal.cell then
              match prefixRun : Machine.runUnits true (n+8) (us.take index) initial with
              | .ok () reached =>
                match initialized : (reached.cellAt alias.source).bind Binding.value with
                | none => none
                | some value =>
                  let pairRun := commuteAliasAt alias literal destDifferent sourceDifferent n reached value initialized
                  let paired := OrderedMachine.run_same n pairSame pairOK
                  let suffix := OrderedMachine.run_same n tailSame tailOK
                  let pairEq := pairRun.trans (congrFun paired reached)
                  let pairTail := bindAt reached pairEq (fun _ state _ => congrFun suffix state)
                  have prefixCandidate :
                      (Machine.runUnits true (n+8) (vs.take index) : M w Unit) initial = .ok () reached := by
                    rw [← congrFun (OrderedMachine.run_same n prefixSame prefixOK) initial]
                    exact prefixRun
                  have leftSplit : us = us.take index ++ ([a, b] ++ tail) := by
                    have cut := List.take_append_drop index us
                    rw [sourceSplit] at cut
                    exact cut.symm
                  have rightSplit : vs = vs.take index ++ ([b', a'] ++ tail') := by
                    have cut := List.take_append_drop index vs
                    rw [targetSplit] at cut
                    exact cut.symm
                  have left : (Machine.runUnits true (n+8) us : M w Unit) =
                      Machine.runUnits true (n+8) (us.take index) >>= fun _ =>
                        Machine.runUnits true (n+8) ([a, b] ++ tail) := by
                    rw [leftSplit]
                    exact append (n+8) (us.take index) ([a, b] ++ tail)
                  have right : (Machine.runUnits true (n+8) vs : M w Unit) =
                      Machine.runUnits true (n+8) (vs.take index) >>= fun _ =>
                        Machine.runUnits true (n+8) ([b', a'] ++ tail') := by
                    rw [rightSplit]
                    exact append (n+8) (vs.take index) ([b', a'] ++ tail')
                  return ⟨by
                    calc
                      (Machine.runUnits true (n+8) us : M w Unit) initial =
                          ((Machine.runUnits true (n+8) (us.take index) >>= fun _ =>
                            Machine.runUnits true (n+8) ([a, b] ++ tail)) : M w Unit) initial :=
                              congrFun left initial
                      _ = ((Machine.runUnits true (n+8) (vs.take index) >>= fun _ =>
                            Machine.runUnits true (n+8) ([b', a'] ++ tail')) : M w Unit) initial := by
                              rw [M.bind_apply, M.bind_apply, prefixRun, prefixCandidate]
                              rw [append (n+8) [a, b] tail, append (n+8) [b', a'] tail']
                              exact pairTail
                      _ = (Machine.runUnits true (n+8) vs : M w Unit) initial :=
                              congrFun right.symm initial⟩
              | _ => none
            else none
          else none
        else none
      else none
    else none
  | _, _ => none

/-- Only the two exchanged units have to be total. The surrounding
schedule can suspend, throw, stop or leave work in the FIFO. -/
theorem commute {a b : LinkedUnit} (x : Write a) (y : Write b) (different : x.cell ≠ y.cell)
    (pre tail : List LinkedUnit) (n : Nat) :
    (Machine.runUnits true (n+8) (pre ++ a :: b :: tail) : M w Unit) =
      Machine.runUnits true (n+8) (pre ++ b :: a :: tail) := by
  rw [append, append]
  apply M.bind_congr rfl
  intro _
  funext s
  obtain ⟨i, first, left⟩ := a
  obtain ⟨j, second, right⟩ := b
  have one := x.step w n
  have two := y.step w n
  simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at one two
  simp only [Machine.runUnits, M.bind_apply, one, two]
  exact congrArg (Machine.runUnits true (n+8) tail)
    (congrArg (fun t : State w => {t with region := 0}) (s.assign_comm _ _ _ _ different))

abbrev EqualRuns (us vs : List LinkedUnit) :=
  ∀ (w : World) n, (Machine.runUnits true (n+8) us : M w Unit) = Machine.runUnits true (n+8) vs

private def replay (us : List LinkedUnit) :
    List Nat → Option (Σ out : List LinkedUnit, PLift (EqualRuns us out))
  | [] => some ⟨us, ⟨fun _ _ => rfl⟩⟩
  | index :: rest => do
    match split : us.drop index with
    | a :: b :: tail =>
      let x ← write? a
      let y ← write? b
      if different : x.cell ≠ y.cell then
        let ⟨out, ⟨more⟩⟩ ← replay (us.take index ++ b :: a :: tail) rest
        return ⟨out, ⟨by
          intro w n
          refine Eq.trans ?_ (more w n)
          have cut := List.take_append_drop index us
          rw [split] at cut
          exact (congrArg (Machine.runUnits true (W := w) (n+8)) cut.symm).trans
            (commute x y different _ _ n)⟩⟩
      else none
    | _ => none

/-- Reuse the schedule planner's adjacent exchanges. Recheck the resulting
linked statements, including their captures, against the actual candidate. -/
def check? (us vs : List LinkedUnit) : Option (PLift (EqualRuns us vs)) := do
  let script ← ExactProjectedSwap.exchanges (us.map (·.id)) 0 (vs.map (·.id))
  let ⟨out, ⟨steps⟩⟩ ← replay us script
  let ⟨same⟩ ← sameUnits? out vs
  if ok : OrderedMachine.compatible out vs then
    return ⟨fun w n => (steps w n).trans (OrderedMachine.run_same same ok n)⟩
  else none

end EsmSplit.Approaches.Operations.MachineExchange

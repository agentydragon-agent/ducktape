module

public import EsmSplit.CoreJS.Frame
public import EsmSplit.CoreJS.GuardedPropertyWrite
public import EsmSplit.CoreJS.KeptPivot
public import EsmSplit.CoreJS.LinkedPivotCheck
public import EsmSplit.CoreJS.MoveLocal
public import EsmSplit.CoreJS.PrivateFrame
public import EsmSplit.CoreJS.Schedule
public import EsmSplit.CoreJS.StateMatch

@[expose] public section

namespace EsmSplit.Approaches.Operations.RegistrationFrame

open CoreJS CoreJS.LinkedBehavior

variable {w : World}

/-- A fresh ordinary field at this exact point in evaluation. Resolve
the receiver through the live environment, including closure captures.
The evidence cannot be reused after a change to the prototype chain. -/
structure LiveField (s : State w) (env : Env) (base : Name) (key : String) where
  receiver : Addr
  bound : readVar env base s = .ok (.obj receiver) s
  write : ∀ call v, setProp call (.obj receiver) (.str key) v s =
    .ok () (s.withOwnData receiver key v)

/-- Only an actual negative lookup counts. In particular an inaccessible
proxy, host stop or inherited accessor is not an absent descriptor. -/
def liveField? (s : State w) (env : Env) (base : Name) (key : String) :
    Option (LiveField s env base key) := do
  match read : readVar env base s with
  | .ok (.obj a) t =>
    have bound : readVar env base s = .ok (.obj a) s := by
      rw [read, (inert_readVar env base).ok read]
    match obj : s.objAt a, found : lookupProp a (.str key) s with
    | some o, .ok none u =>
      have miss : lookupProp a (.str key) s = .ok none s := by
        rw [found, (inert_lookupProp a (.str key)).ok found]
      if ok : a.region ≠ 0 ∧ o.array = false ∧ o.integerView = none ∧ o.extensible = true ∧
          missingIntegerIndexOwner s a (.str key) = none then
        have absent : hasProp (.str key) (.obj a) s = .ok (.bool false) s := by
          simp only [hasProp, M.bind_apply, show toKey (.str key) s = .ok (.str key) s from rfl, miss]
          rfl
        return ⟨a, bound, fun call v => setProp_after_absent obj ok.2.1 ok.2.2.1 ok.2.2.2.1
          (World.sealedBy_of_region ok.1) absent ok.2.2.2.2 call v (State.rootWriteViolation_of_region ok.1 _)⟩
      none
    | _, _ => none
  | _ => none

/-- A registration that exits early can strand the private write. In
particular the throw carries exactly the original error and all effects,
including callback writes, except for this single cell. -/
def Matched (a : Addr) (v : Val) (early late : Res w Unit) : Prop :=
  early = late ∨ (∀ t, late ≠ .ok () t) ∧ early = PrivateFrame.replay a v late

theorem Matched.normal {a v} {early late : Res w Unit} (h : Matched a v early late) (t : State w) :
    early = .ok () t ↔ late = .ok () t := by
  rcases h with same | ⟨no, replay⟩
  · rw [same]
  · rw [replay]
    cases late <;> simp_all [PrivateFrame.replay]

private theorem reset {s t : State w} {us : List LinkedUnit} {n}
    (root : s.region = 0) (h : runUnits n us s = .ok () t) : t.region = 0 := by
  induction us generalizing s with
  | nil => cases h; exact root
  | cons u us ih =>
    obtain ⟨i, st, env⟩ := u
    obtain ⟨_, _, step, rest⟩ := bind_ok h
    apply ih _ rest
    simpa using congrArg State.region (runUnit_region_zero step)

theorem literal {env : Env} {x : Name} {a : Addr} (link : env.vars.lookup x = some a)
    (b : Bool) (id n : Nat) (s : State w) (root : s.region = 0) :
    runUnits (n + 2) [(id, .decl .const x (.bool b), env)] s = .ok () (s.assign a (.bool b)) := by
  have val : evalExpr (W := w) (n+1) env (.bool b) = pure (.bool b) := rfl
  simp only [runUnits, runUnit, CoreJS.inRegion, execStmt, val, pure_bind, initVar, link]
  cases s
  simp only at root
  subst_vars
  rfl

/-- The numeric var starts as a writable undefined cell. Its write must
still succeed after any framed prefix, not just in the link state. -/
theorem number {env : Env} {x : Name} {a : Addr} (link : env.vars.lookup x = some a)
    (v : Float) (id n : Nat) (s : State w) (root : s.region = 0)
    (cell : s.cellAt a = some ⟨some .undef, true⟩) :
    runUnits (n + 2) [(id, .decl .var x (.num v), env)] s = .ok () (s.assign a (.num v)) := by
  have val : evalExpr (W := w) (n+1) env (.num v) = pure (.num v) := rfl
  have read : ({ s with region := id + 1 } : State w).cellAt a = some ⟨some .undef, true⟩ := cell
  simp only [runUnits, runUnit, CoreJS.inRegion, execStmt, val, pure_bind, writeVar, link,
    M.bind_apply, modifyState, getState, read]
  cases s
  simp only at root
  subst_vars
  rfl

structure Write (ready : State World.probe) (pivot : LinkedUnit) where
  cell : Addr
  value : Val
  step : ∀ {w : World} (n : Nat) (s : State w), s.region = 0 → s.cellAt cell = ready.cellAt cell →
    runUnits (n+2) [pivot] s = .ok () (s.assign cell value)

def write? (ready : State World.probe) : (pivot : LinkedUnit) → Option (Write ready pivot)
  | (id, .decl .const x (.bool b), env) => do
    let some a := env.vars.lookup x | none
    if h : env.vars.lookup x = some a ∧ ready.cellAt a = some ⟨none, false⟩ then
      return ⟨a, .bool b, fun n s root _ => literal h.1 b id n s root⟩
    none
  | (id, .decl .var x (.num v), env) => do
    let some a := env.vars.lookup x | none
    if h : env.vars.lookup x = some a ∧ ready.cellAt a = some ⟨some .undef, true⟩ then
      return ⟨a, .num v, fun n s root same => number h.1 v id n s root (same.trans h.2)⟩
    none
  | _ => none

/-- A failed prefix never reaches the exchange. Only a state-bearing
exit between the two writes can strand a private initialization. -/
def noStrand (s : State w) (pre : List LinkedUnit) (call : LinkedUnit) (fuel : Nat) : Bool :=
  match runUnits fuel pre s with
  | .ok _ t =>
    match runUnits fuel [call] t with
    | .throw .. | .unknown .. => false
    | _ => true
  | _ => true

def Crossed (a : Addr) (v : Val) (settled : Bool) (early late : Res w Unit) : Prop :=
  Matched a v early late ∧ (settled = true → early = late)

/-- The suffix starts in the same state after a normal crossing. A
throw or stop may instead expose the earlier write. -/
theorem cross {ready : State World.probe} {pivot : LinkedUnit} (write : Write ready pivot)
    {roots : List (Option Addr)} {s : State w} {pre : List LinkedUnit} {call : LinkedUnit}
    (init : s.cellAt write.cell = ready.cellAt write.cell) (nz : write.cell.region ≠ 0)
    (root : s.region = 0) (access : Access roots (PrivateFrame.Visible write.cell.region) s)
    (prefixSafe : pre.all (PrivateFrame.permits write.cell.region))
    (safe : PrivateFrame.permits write.cell.region call)
    (tail : List LinkedUnit) (n : Nat) :
    Crossed write.cell write.value (noStrand s pre call (n+2))
      (runUnits (n+2) (pre ++ [pivot] ++ [call] ++ tail) s)
      (runUnits (n+2) (pre ++ [call] ++ [pivot] ++ tail) s) := by
  obtain ⟨_, visible, kept⟩ := PrivateFrame.suffix nz access pre prefixSafe write.value (n+2)
  simp only [List.append_assoc, runUnits_append, M.bind_apply, noStrand]
  cases hp : runUnits (n+2) pre s with
  | ok u t =>
    have root' := reset root hp
    rw [hp] at visible kept
    have cell : t.cellAt write.cell = ready.cellAt write.cell := Eq.trans kept init
    obtain ⟨replay, _, stays⟩ := PrivateFrame.suffix nz visible.2 [call] (by simpa using safe) write.value (n+2)
    dsimp only
    rw [write.step n t root' cell]
    dsimp only
    rw [replay]
    cases hr : runUnits (n+2) [call] t with
    | ok u r =>
      dsimp only [PrivateFrame.replay]
      rw [hr] at stays
      rw [write.step n r (reset root' hr) (Eq.trans stays cell)]
      exact ⟨Or.inl rfl, fun _ => rfl⟩
    | throw | unknown => exact ⟨Or.inr ⟨by intro t; simp, rfl⟩, by simp⟩
    | fuel | violated => exact ⟨Or.inl rfl, fun _ => rfl⟩
  | throw | unknown | fuel | violated => exact ⟨Or.inl rfl, fun _ => rfl⟩

variable {p q : Program}

structure Certificate (p q : Program) where
  cell : Addr
  value : Val
  exports : SameExports p q
  ready : State World.probe
  pre : List LinkedUnit
  call : LinkedUnit
  runs : ∀ w display n, Crossed cell value (noStrand (linkState w display ready) pre call (n+2))
    (runProgram w display (n+2) p) (runProgram w display (n+2) q)

theorem Certificate.normal (c : Certificate p q) : NormalEquivalent (fun _ => True) p q := by
  intro w _ d t
  constructor
  · rintro ⟨n, run, done⟩
    exact ⟨n+2, ((c.runs w d n).1.normal t).mp (fuel_mono run done (by omega)), done⟩
  · rintro ⟨n, run, done⟩
    exact ⟨n+2, ((c.runs w d n).1.normal t).mpr (fuel_mono run done (by omega)), done⟩

/-- The private cell must be pending at link time, outside the public
roots, and absent from every reachable row and captured prefix binding.
Both actual schedules are checked; callers supply only a proposed cut. -/
def check? (pair : CheckedProbePair p q) (pre : List LinkedUnit) (pivot call : LinkedUnit)
    (tail : List LinkedUnit) : Option (Certificate p q) := do
  let write ← write? pair.before.ready pivot
  let cell := write.cell
  let some entries := exports World.probe p | none
  let roots := entries.map fun item => some item.2
  let ready := pair.before.ready
  guard (cell.region == pivot.id + 1)
  let ⟨same⟩ ← StateMatch.probe pair.before.ready pair.after.ready
  let ⟨first⟩ ← sameUnits? (unitsOf pair.before.linked) (pre ++ [pivot] ++ [call] ++ tail)
  let ⟨second⟩ ← sameUnits? (unitsOf pair.after.linked) (pre ++ [call] ++ [pivot] ++ tail)
  if valid : exportsMatchFrom pair.before pair.after ∧
      cell.region ≠ 0 ∧ ready.region = 0 ∧ accessOk ready roots (outsideRegion cell.region) ∧
      pre.all (PrivateFrame.permits cell.region) ∧ PrivateFrame.permits cell.region call then
    return ⟨cell, write.value, pair.sameExports valid.1,
      ready, pre, call, by
      obtain ⟨_, nz, root, closed, preOk, callOk⟩ := valid
      intro w d n
      rw [run_after_link _ (pair.before.forWorld w d), run_after_link _ (pair.after.forWorld w d)]
      change Crossed _ _ _
        (runUnits _ (unitsOf pair.before.linked) (linkState w d pair.before.ready))
        (runUnits _ (unitsOf pair.after.linked) (linkState w d pair.after.ready))
      rw [← same, runUnits_same _ first, runUnits_same _ second]
      exact cross (s := linkState w d ready) write rfl nz root
        (Access.linkState (accessOk_outsideRegion closed)) preOk callOk tail n⟩
  none

/-- A throw after the initializer is distinguishable even if no closure
could read it. Missing bindings, other errors and stops do not count. -/
def atThrow (cell : Addr) (err : Val) : Res w Unit → Option (Option Val)
  | .throw e t => if e = err then (t.cellAt cell).map (·.value) else none
  | _ => none

theorem Certificate.notAllOutcomes (c : Certificate p q) {worlds : World → Prop}
    {d : Display} {fuel : Nat} {err : Val} (hw : worlds w)
    (early : atThrow c.cell err (runProgram w d fuel p) = some (some c.value))
    {initial : Option Val}
    (late : atThrow c.cell err (runProgram w d fuel q) = some initial)
    (different : some c.value ≠ initial) :
    ¬ ScheduleEquivalent .allOutcomes worlds p q := by
  intro h
  rw [h w hw d fuel, late] at early
  exact different (Option.some.inj early.symm)

end EsmSplit.Approaches.Operations.RegistrationFrame

end

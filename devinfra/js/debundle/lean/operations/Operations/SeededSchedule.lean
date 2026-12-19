module

public import Operations.PreparedSeed
public import Operations.IndexedCopySuffix
public import Operations.LiteralChain
public import Operations.LinkedSeedCopies

public section

namespace EsmSplit.Approaches.Operations.SeededSchedule

open CoreJS CoreJS.LinkedBehavior ScalarFrames IndexedCopySuffix ScheduleFrontier

private structure Both (us vs : List LinkedUnit) (s : State World.probe) : Prop where
  eval : ∀ w d n, runUnits n us (linkState w d s) = runUnits n vs (linkState w d s)
  mach : ∀ w d n, Machine.runUnits n us (linkState w d s) = Machine.runUnits n vs (linkState w d s)

private def seedValue? (s : State World.probe) (a : Addr) :
    Option { v : Val // s.cellAt a = some ⟨some v, false⟩ } :=
  match s.cellAt a with
  | some ⟨some v, false⟩ => some ⟨v, rfl⟩
  | _ => none

private def prepare (u : LinkedUnit) (prev : Option ScopeIndex) :
    Option (ScopeIndex × {c : Copy u // resolve u = some c}) :=
  match u with
  | (id, .decl .var x (.var name), env) => do
    let index := ScopeIndex.of env.vars prev
    match h : PreparedSeed.resolve env index x name with
    | none => none
    | some r =>
      have eq := (PreparedSeed.resolve_eq env index x name).symm.trans h
      return (index.val, ⟨⟨id, env, x, name, r, rfl⟩, by simp [resolve, eq]⟩)
  | _ => none

private def live? (s : State World.probe) (a : Addr) :
    Option {z : Val // s.cellAt a = some ⟨some z, true⟩} :=
  match s.cellAt a with
  | some ⟨some z, true⟩ => some ⟨z, rfl⟩
  | _ => none

private def walk (idx : ScheduleIndex) (row : Nat → LinkedUnit)
    (s : State World.probe) (src : Addr) {v}
    (seed : s.cellAt src = some ⟨some v, false⟩)
    (prev : Option ScopeIndex) (f : Frontier) (ids : List Nat) :
    Except String (PLift ((∀ i ∈ ids, ∃ c : Copy (rowAt idx row i),
      resolve (rowAt idx row i) = some c ∧ c.binding.src = src ∧ GuardedSeed.Guard c.binding s v) ∧
      ScheduleFrontier.scan (effects idx row) idx.rank f ids = true)) :=
  match ids with
  | [] => .ok ⟨⟨by simp, scan_nil _ _ _⟩⟩
  | i :: rest => do
    let some (next, ⟨c, found⟩) := prepare (rowAt idx row i) prev
      | throw "expected copies of the producer"
    let .isTrue same := decEq c.binding.src src | throw "expected copies of the producer"
    let some ⟨z, live⟩ := live? s c.binding.dest | throw "expected copies of the producer"
    let e := some c.access
    -- Preserve the reference checker's guard-first diagnostics: advance the
    -- frontier once, but let a bad guard anywhere in the tail win.
    let permitted := allowed f (idx.rank i) e
    let ⟨⟨guards, scanned⟩⟩ ← walk idx row s src seed (some next) (advance f (idx.rank i) e) rest
    if ok : permitted then
      return ⟨⟨by
        intro j hj
        rcases List.mem_cons.mp hj with eq | mem
        · subst j
          exact ⟨c, found, same, by rw [same]; exact seed, z, live⟩
        · exact guards j mem, by
        have h : effects idx row i = e := by simp [effects, found, e]
        rw [scan_cons, h]
        exact Bool.and_eq_true_iff.mpr ⟨ok, scanned⟩⟩⟩
    else throw "conflicting copy schedule"

private def suffix (xs ys : List Nat) (row : Nat → LinkedUnit)
    (s : State World.probe) (src : Addr) :
    Except String (PLift (Both (xs.map row) (ys.map row) s)) := do
  let some ⟨v, seed⟩ := seedValue? s src | throw "seed not live"
  let idx := ScheduleIndex.ofKeys xs ys
  let ⟨⟨ready, scanned⟩⟩ ← walk idx row s src seed none {} idx.source
  let .ok ⟨keys⟩ := idx.checkKeys | throw "conflicting copy schedule"
  have ok := ScheduleIndex.validated keys scanned
  have actual (w : World) (d : Display) : Ready idx row src v (linkState w d s) := by
    intro i hi
    obtain ⟨c, found, shared, g⟩ := ready i hi
    exact ⟨c, found, shared, g.ofBindings rfl rfl⟩
  have keep (w : World) : Keep w := by
    intro e f x y p q a b t value ga gb share
    exact GuardedSeedPair.preserve ga gb share
  return ⟨⟨fun w d n => by
      simpa [idx, ScheduleIndex.ofKeys] using IndexedCopySuffix.evaluator ok (actual w d) (keep w) n,
      fun w d n => by
      simpa [idx, ScheduleIndex.ofKeys] using IndexedCopySuffix.machine ok (actual w d) (keep w) n⟩⟩

def checkSuffix (xs ys : List Nat) (row : Nat → LinkedUnit)
    (s : State World.probe) (src : Addr) : Except String Unit := do
  let _ ← suffix xs ys row s src
  return ()

theorem post_linkState {us} (chain : LiteralChain.Writes us) (s : State World.probe)
    (w : World) (d : Display) :
    chain.post (linkState w d s) = linkState w d (chain.post s) := by
  induction chain generalizing s with
  | nil => rfl
  | cons x xs ih => exact ih {s.assign x.cell x.value with region := 0}

private def rows (s : State World.probe) (row : Nat → LinkedUnit)
    (pre : List Nat) (producer : Nat) (xs ys : List Nat) :
    Except String (PLift (Both ((pre ++ xs).map row) ((pre ++ ys).map row) s)) := do
  let some chain := LiteralChain.check? (pre.map row) | throw "nonliteral prefix"
  let some write := Write.check? (row producer) | throw "missing producer"
  let ⟨a⟩ ← suffix xs ys row (chain.post s) write.cell
  return ⟨⟨by
    intro w d n
    have app := OrderedRows.append (runUnits n (W := w)) (execStmt n) (fun _ _ => rfl) rfl
    rw [List.map_append, List.map_append, app, app, M.bind_apply, M.bind_apply, LiteralChain.evaluator chain]
    by_cases low : n < 2 ∧ (pre.map row).isEmpty = false
    · rw [ite_eq_left low]
    rw [ite_eq_right low, post_linkState chain]
    exact a.eval w d n, by
    intro w d n
    have app := OrderedRows.append (Machine.runUnits n (W := w)) (Machine.execStmt n) (fun _ _ => rfl) rfl
    rw [List.map_append, List.map_append, app, app, M.bind_apply, M.bind_apply, LiteralChain.machine chain]
    by_cases low : n < 4 ∧ (pre.map row).isEmpty = false
    · rw [ite_eq_left low]
    rw [ite_eq_right low, post_linkState chain]
    exact a.mach w d n⟩⟩

open AlignedScalarRows

/-- Supply the common prefix before the producer. All remaining units must copy its cell. -/
def certifyPair (pair : CheckedProbePair p q) (prior : List Nat) (producer : Nat) :
    Except String (PLift (LinkedSeedCopies.Certificate p q)) := do
  let full := ScheduleIndex.ofKeys (source pair) (target pair)
  let prepared ← checkWith pair (C := True) fun _ => do
    let ⟨keys⟩ ← full.checkKeys
    have c := ScheduleIndex.coverage keys
    return ⟨⟨trivial, by simpa [full, ScheduleIndex.ofKeys] using c.distinct,
      by simpa [full, ScheduleIndex.ofKeys] using c.keyPerm⟩⟩
  let align := prepared.aligned
  let pre := prior ++ [producer]
  let xs := (source pair).drop pre.length
  let ys := (target pair).drop pre.length
  let .isTrue l := decEq (source pair) (pre ++ xs) | throw "source prefix"
  let .isTrue r := decEq (target pair) (pre ++ ys) | throw "candidate prefix"
  let ⟨ex⟩ ← rows pair.before.ready prepared.lookup pre producer xs ys
  return ⟨⟨by
    intro w d n
    simp only [runProgram, M.bind_apply, link_from_probe pair.before w d, link_from_probe pair.after w d, ← align.ready]
    apply (congrFun (align.left.eval n) _).trans
    refine Eq.trans ?_ (congrFun (align.right.eval n) _).symm
    change runUnits n ((AlignedScalarRows.source pair).map (row pair)) _ = runUnits n ((AlignedScalarRows.target pair).map (row pair)) _
    rw [l, r, ← prepared.agrees]
    exact ex.eval w d n, by
    intro w d n
    simp only [beforeJobs, M.bind_apply, link_from_probe pair.before w d, link_from_probe pair.after w d, ← align.ready]
    apply (align.left.machine n _).trans
    refine Eq.trans ?_ (align.right.machine n _).symm
    change Machine.runUnits n ((AlignedScalarRows.source pair).map (row pair)) _ = Machine.runUnits n ((AlignedScalarRows.target pair).map (row pair)) _
    rw [l, r, ← prepared.agrees]
    exact ex.mach w d n⟩⟩

def check (p q : Program) (prior : List Nat) (producer : Nat) :
    Except String (PLift (LinkedSeedCopies.Certificate p q)) := do
  certifyPair (← checkProbePair p q) prior producer

end EsmSplit.Approaches.Operations.SeededSchedule

end

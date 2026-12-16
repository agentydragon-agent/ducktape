module

import Operations.MachineReadBudget
public import Operations.MachineRegion
public import Operations.MachineSchedule
public import EsmSplit.CoreJS.MachineExtentAll

public section

namespace EsmSplit.Approaches.Operations.MachineUniform

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior OrderedMachine

variable {w : World} {u : LinkedUnit} {peer n : Nat} {s t : State w}

abbrev action (w : World) (n : Nat) (u : LinkedUnit) : M w Flow :=
  CoreJS.inRegion u.id (Machine.execStmt (n+2) u.env u.stmt)

abbrev Confined (peer : Nat) (u : LinkedUnit) :=
  ∀ w n, Local (u.id+1) (fun c => c.region ≠ peer+1)
    (Machine.execStmt (n+2) u.env u.stmt : M w Flow)

/-- No observable abrupt exit. Fuel exhaustion carries no partial state. -/
@[expose] def Safe (u : LinkedUnit) : Prop :=
  ∀ w n (s : State w), u.id+1 < s.heap.size →
    action w n u s = .fuel ∨ ∃ t, action w n u s = .ok .normal t

private inductive Initializer : Expr → Prop where
  | literal {e : Expr} {v : Val} (lit : e.literalValue? = some v) : Initializer e
  | regexp (data : RegExpData) : Initializer (.regexp data)
  | array {e cost o} (arr : array? e = some (cost, o)) : Initializer e

private def initializer? : (e : Expr) → Option (PLift (Initializer e))
  | .regexp data => some ⟨.regexp data⟩
  | e =>
    match lit : e.literalValue? with
    | some _ => some ⟨.literal lit⟩
    | none =>
      match arr : array? e with
      | some (_, _) => some ⟨.array arr⟩
      | none => none

private theorem safeDeclaration {env : Env} {x : Name} {dest : Addr} {kind : DeclKind}
    {id : Nat} {e : Expr} (lexical : kind ≠ .var) (found : env.vars.lookup x = some dest)
    (rhs : Initializer e) :
    Safe (id, .decl kind x e, env) := by
  intro w n s size
  have done (v : Val) (m : Nat) (t : State w) :
      (Machine.run m (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) t = .fuel ∨
      ∃ z, (Machine.run m (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) t =
        .ok .normal z := by
    cases m with
    | zero => exact .inl rfl
    | succ m =>
      have step : (Machine.run (m+1) (.ret (.val v), [.declStmt env kind x]) : M w Ret) =
          (setCell dest v >>= fun _ => Machine.run m (.ret (.flow .normal), [])) := by
        simp only [Machine.run, Config.stop?, Config.finished?, Config.pause?, Machine.step,
          resume, Ret.val?, pure_bind, beq_iff_eq, lexical, ↓reduceIte, initVar, found]
        rfl
      rw [step]
      cases m with
      | zero => exact .inl rfl
      | succ => exact .inr ⟨_, rfl⟩
  change id+1 < s.heap.size at size
  have allocate (o : Obj) : ∃ a t, alloc o { s with region := id+1 } = .ok a t := by
    simp only [alloc, Array.getElem?_eq_getElem size]
    exact ⟨_, _, rfl⟩
  simp only [action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
  suffices Machine.execStmt (n+2) env (.decl kind x e) {s with region := id+1} = .fuel ∨
      ∃ t, Machine.execStmt (n+2) env (.decl kind x e) {s with region := id+1} = .ok .normal t by
    rcases this with out | ⟨_, out⟩ <;> rw [out]
    · exact .inl rfl
    · exact .inr ⟨_, rfl⟩
  cases rhs with
  | literal lit =>
    rw [literalTwo lit]
    exact done _ _ _
  | regexp data =>
    obtain ⟨a, t, ok⟩ := allocate (regexpObject data)
    have run := MachineRegExpLiteral.expression (env := env) ok [.declStmt env kind x] n
    have finish := done (.obj a) n t
    simp only [M.bind_apply] at finish
    rw [← run] at finish
    exact finish
  | @array _ cost o arr =>
    rw [arrayDecl arr env kind x n]
    cases n-cost with
    | zero => exact .inl rfl
    | succ m =>
      obtain ⟨a, t, ok⟩ := allocate o
      rw [arrayRun, bind_assoc, bind_of_ok ok]
      exact done (.obj a) m t

/-- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
for literal elements and elisions, or [RegExpCreate](https://tc39.es/ecma262/#sec-regexpcreate)
for a parsed literal. A lexical declaration initializes
a linked binding; assignment to a live var could throw. -/
def safe? : (u : LinkedUnit) → Option (PLift (Safe u))
  | (_, .decl kind x e, env) => do
    if lexical : kind ≠ .var then
      let some dest := (env.vars.lookup x).attach | none
      let ⟨rhs⟩ ← initializer? e
      return ⟨safeDeclaration lexical dest.property rhs⟩
    else none
  | _ => none

variable {a b : LinkedUnit}

/-- A prefix can establish that a read will succeed. It must still succeed
after the peer has changed its own region. -/
@[expose] def Available (u : LinkedUnit) (peer : Nat) (s : State w) : Prop :=
  ∀ n (t : State w), (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
    u.id+1 < t.heap.size →
    action w n u t = .fuel ∨ ∃ z, action w n u t = .ok .normal z

private theorem outcomes (left : Confined b.id a)
    (x : Available a b.id s) (y : Available b a.id s)
    (ha : a.id+1 < s.heap.size) (hb : b.id+1 < s.heap.size) (n : Nat) :
    Machine.runUnits (n+2) [a,b] s = .fuel ∨
      ∃ v t, action w n a s = .ok .normal v ∧ action w n b v = .ok .normal t := by
  change (action w n a >>= fun _ => action w n b >>= fun _ => pure ()) s = .fuel ∨ _
  rcases x n s (fun _ _ => rfl) ha with out | ⟨v, first⟩
  · left; simp only [M.bind_apply, out]
  have ran : Machine.runUnits (n+2) [a] s = .ok () v := by
    change (action w n a >>= fun _ => pure ()) s = _
    rw [bind_of_ok first]
    rfl
  have stable (c : Addr) (away : c.region ≠ a.id+1) : v.cellAt c = s.cellAt c := by
    obtain ⟨z, done, rfl⟩ := inRegion_ok_state first
    obtain ⟨H, C, rfl, _⟩ := left w n _ _ _ _ (Sees.refl rfl) done
    exact (State.cellAt_put {s with region := a.id+1} _ H C c).trans (ite_eq_right away)
  rcases y n v stable (by rwa [(Extent.regions ran).1]) with out | ⟨t, second⟩
  · left; simp only [M.bind_apply, first, out]
  exact .inr ⟨v, t, first, second⟩

private theorem swap (left : Confined b.id a) (right : Confined a.id b)
    (diff : a.id ≠ b.id) {v : State w} (first : action w n a s = .ok .normal v)
    (second : action w n b v = .ok .normal t) :
    Machine.runUnits (n+2) [a,b] s = Machine.runUnits (n+2) [b,a] s := by
  obtain ⟨_, one, two⟩ := local_inRegion_commute diff (left w n) (right w n)
    (fun _ h => h) (fun _ h => h) _ _ _ _ _ first second
  change (action w n a >>= fun _ => action w n b >>= fun _ => pure ()) s =
    (action w n b >>= fun _ => action w n a >>= fun _ => pure ()) s
  rw [bind_of_ok first, bind_of_ok second, bind_of_ok one, bind_of_ok two]

theorem commute (left : Confined b.id a) (right : Confined a.id b) (diff : a.id ≠ b.id)
    (x : Available a b.id s) (y : Available b a.id s) (ha : a.id+1 < s.heap.size) (hb : b.id+1 < s.heap.size) (n : Nat) :
    Machine.runUnits (n+2) [a,b] s = Machine.runUnits (n+2) [b,a] s := by
  rcases outcomes left x y ha hb n with out | ⟨_, _, first, second⟩
  · rcases outcomes right y x hb ha n with out' | ⟨_, _, first, second⟩
    · exact out.trans out'.symm
    · exact (swap right left diff.symm first second).symm
  · exact swap left right diff first second

/-- [BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization)
of a closed scalar writes only the linked lexical cell. Replay the exact
expression cost in every reached state, including short runs. In particular
a numeric `+` needs no general assumption about object conversion. -/
theorem closedDeclaration {id cost : Nat} {kind : DeclKind} {x : Name} {e : Expr}
    {env : Env} {dst : Addr} {v : Val} (lexical : kind ≠ .var)
    (found : env.vars.lookup x = some dst) (own : dst.region = id+1)
    (read : ∀ w (t : State w), MachineProjection.Reads t env e cost v) :
    Safe (id, .decl kind x e, env) ∧ Confined peer (id, .decl kind x e, env) := by
  constructor
  · intro w n s _
    let active := {s with region := id+1}
    have store : (if kind == .var then writeVar env x v else initVar env x v) active =
        .ok () (active.assign dst v) := by
      simp only [beq_iff_eq, lexical, ↓reduceIte, initVar, found]
      rfl
    simp only [action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
    rw [MachineDeclaration.complete (read w active) store]
    by_cases short : n+2 < cost+3
    · rw [ite_eq_left short]
      exact .inl rfl
    · rw [ite_eq_right short]
      exact .inr ⟨_, rfl⟩
  · intro w n
    refine MachineRegion.declaration ?_ ?_ kind (n+2)
    · intro k _ cont m
      have run : (Machine.run m (.expr env e, k) : M w Ret) =
          Machine.run (m-cost) (.ret (.val v), k) :=
        funext fun t => MachineProjection.Reads.run (read w t) k m
      rw [run]
      exact cont _ _
    · intro c h
      rw [found] at h
      exact (Option.some.inj h) ▸ own

private def closed? (ready : State World.probe) (peer : Nat) :
    (u : LinkedUnit) → Option (PLift (Safe u ∧ Confined peer u))
  | (id, .decl kind x e, env) => do
    let some dst := (env.vars.lookup x).attach | none
    if ok : kind ≠ .var ∧ dst.val.region = id+1 then
      let rhs ← MachineReadBudget.closed? ready env e
      return ⟨closedDeclaration ok.1 dst.property ok.2 rhs.run⟩
    else none
  | _ => none

abbrev AvailableAfter (ready : State World.probe) (pre : List LinkedUnit) (u : LinkedUnit) (peer : Nat) :=
  ∀ {w : World} {s t : State w} {n : Nat},
    s.cells = ready.cells → Machine.runUnits n pre s = .ok () t → Available u peer t

/-- Check extent at link time. A prefix that throws, violates a contract or
runs out of fuel never executes the exchanged units. -/
def step? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit)
    (canRun : ∀ u peer, Option (PLift (AvailableAfter ready pre u peer))) :
    Option (PLift (∀ w d n,
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  if ok : a.id ≠ b.id ∧ a.id+1 < ready.heap.size ∧ b.id+1 < ready.heap.size then
    let check (u : LinkedUnit) (peer : Nat) : Option (PLift (AvailableAfter ready pre u peer ∧ Confined peer u)) := do
      if let some ⟨run⟩ := canRun u peer then
        if let some ⟨frame⟩ := MachineRegion.confined? peer u then return ⟨run, frame⟩
      let ⟨safe, frame⟩ ← closed? ready peer u
      return ⟨fun _ _ m v _ size => safe _ m v size, frame⟩
    let ⟨x, left⟩ ← check a b.id
    let ⟨y, right⟩ ← check b a.id
    return ⟨by
      intro w d n
      rw [MachineExchange.append, MachineExchange.append, M.bind_apply, M.bind_apply]
      cases ran : Machine.runUnits (n+2) pre (linkState w d ready) with
      | ok v t =>
        cases v
        have size : t.heap.size = ready.heap.size := (Extent.regions ran).1
        have same := commute (s := t) left right ok.1 (x rfl ran) (y rfl ran) (size ▸ ok.2.1) (size ▸ ok.2.2) n
        change Machine.runUnits (n+2) ([a,b] ++ tail) t =
          Machine.runUnits (n+2) ([b,a] ++ tail) t
        simp only [MachineExchange.append, M.bind_apply, same]
      | _ => rfl⟩
  else none

end EsmSplit.Approaches.Operations.MachineUniform

module

import Operations.MachineClosureStep
import Operations.MachineReadBudget
public import EsmSplit.CoreJS.FunctionTotal
public import Operations.MachineRegion
import Operations.MachineWriter
public import Operations.MachineSchedule
public import EsmSplit.CoreJS.MachineExtentAll

public section

namespace EsmSplit.Approaches.Operations.MachineExchange

open CoreJS

/-- GetBindingValue (#sec-declarative-environment-records-getbindingvalue-n-s)
needs an initialized binding. Only a var destination requires mutability. -/
abbrev LiveUnder (P : (w : World) → State w → Prop) (c : Addr) (mutable : Bool) :=
  ∀ {w : World} {s : State w}, P w s → ∃ v, s.cellAt c = some ⟨some v, mutable⟩

abbrev Lookup (P : (w : World) → State w → Prop) :=
  (c : Addr) → Option {mutable // LiveUnder P c mutable}

def writable? {P : (w : World) → State w → Prop} (lookup : Lookup P) (kind : DeclKind) (dst : Addr) :
    Option (PLift (kind = .var → LiveUnder P dst true)) :=
  if h : kind = .var then do
    let ⟨true, ok⟩ ← lookup dst | none
    return ⟨fun _ => ok⟩
  else some ⟨fun eq => (h eq).elim⟩

end EsmSplit.Approaches.Operations.MachineExchange

namespace EsmSplit.Approaches.Operations.MachineUniform

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior OrderedMachine

variable {w : World} {u : LinkedUnit} {peer n : Nat} {s t : State w}

abbrev action (w : World) (n : Nat) (u : LinkedUnit) : M w Flow :=
  CoreJS.inRegion u.id (Machine.execStmt (n+2) u.env u.stmt)

abbrev Confined (w : World) (peer : Nat) (u : LinkedUnit) :=
  ∀ n, Local (u.id+1) (fun c => c.region ≠ peer+1)
    (Machine.execStmt (n+2) u.env u.stmt : M w Flow)

/-- A lexical declaration initializes its cell. A var declaration uses
PutValue, so the reached mutable binding must still be initialized. -/
abbrev Writable (kind : DeclKind) (dst : Addr) (s : State w) :=
  kind = .var → ∃ old, s.cellAt dst = some ⟨some old, true⟩

/-- The peer may change cells in its own region before the assignment. -/
def destination? {P : (w : World) → State w → Prop} (lookup : MachineExchange.Lookup P)
    (kind : DeclKind) (dst : Addr) (peer : Nat) :
    Option (PLift (∀ {w} {s : State w}, P w s → ∀ t : State w,
      (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) → Writable kind dst t)) := do
  let ⟨live⟩ ← MachineExchange.writable? lookup kind dst
  if away : kind = .var → dst.region ≠ peer+1 then
    return ⟨by
      intro w s reached t agree isVar
      obtain ⟨old, cell⟩ := live isVar reached
      exact ⟨old, (agree dst (away isVar)).trans cell⟩⟩
  else none

theorem store {env : Env} {x : Name} {dest : Addr} {kind : DeclKind}
    (found : env.vars.lookup x = some dest) (live : Writable kind dest s) (v : Val) :
    (if kind == .var then writeVar env x v else initVar env x v) s = .ok () (s.assign dest v) := by
  split
  · rename_i isVar
    obtain ⟨old, cell⟩ := live (beq_iff_eq.mp isVar)
    exact MachineWriter.writeLive found cell v
  · simp only [initVar, found]; rfl

theorem safeDeclaration {env : Env} {x : Name} {dest : Addr} {kind : DeclKind}
    {id : Nat} {e : Expr} (live : Writable kind dest s) (found : env.vars.lookup x = some dest)
    {cost : Nat} {o : Obj} (arr : array? e = some (cost, o)) (n : Nat) (size : id+1 < s.heap.size) :
    action w n (id, .decl kind x e, env) s = .fuel ∨
      ∃ t, action w n (id, .decl kind x e, env) s = .ok .normal t := by
  have done (v : Val) (m : Nat) (t : State w) (cells : t.cells = s.cells) :
      (Machine.run m (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) t = .fuel ∨
      ∃ z, (Machine.run m (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) t =
        .ok .normal z := by
    cases m with
    | zero => exact .inl rfl
    | succ m =>
      have writable : Writable kind dest t := by simpa only [Writable, State.cellAt, cells] using live
      have step : Machine.run (m+1) (.ret (.val v), [.declStmt env kind x]) t =
          Machine.run m (.ret (.flow .normal), []) (t.assign dest v) := by
        change ((Next.over [] <$> guarded (do
          if kind == .var then writeVar env x v else initVar env x v
          give (.flow .normal))) >>= Machine.run m) t = _
        have finish := store found writable v
        cases kind <;> simp only [map_eq_pure_bind, guarded, attempt, beq_iff_eq, reduceCtorEq,
          ↓reduceIte, M.bind_apply] at finish ⊢ <;> rw [finish] <;> rfl
      simp only [M.bind_apply, step]
      cases m with
      | zero => exact .inl rfl
      | succ => exact .inr ⟨_, rfl⟩
  change id+1 < s.heap.size at size
  have allocate (o : Obj) : ∃ a t, alloc o { s with region := id+1 } = .ok a t ∧ t.cells = s.cells := by
    simp only [alloc, Array.getElem?_eq_getElem size]
    exact ⟨_, _, rfl, rfl⟩
  simp only [action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
  suffices Machine.execStmt (n+2) env (.decl kind x e) {s with region := id+1} = .fuel ∨
      ∃ t, Machine.execStmt (n+2) env (.decl kind x e) {s with region := id+1} = .ok .normal t by
    rcases this with out | ⟨_, out⟩ <;> rw [out]
    · exact .inl rfl
    · exact .inr ⟨_, rfl⟩
  have array (o : Obj) (m : Nat) :
      (arrayRun env kind x o m >>= Ret.flow?) {s with region := id+1} = .fuel ∨
        ∃ t, (arrayRun env kind x o m >>= Ret.flow?) {s with region := id+1} = .ok .normal t := by
    cases m with
    | zero => exact .inl rfl
    | succ m =>
      obtain ⟨a, t, ok, cells⟩ := allocate o
      rw [arrayRun, bind_assoc, bind_of_ok ok]
      exact done (.obj a) m t cells
  rw [arrayDecl arr env kind x n]
  exact array o _

variable {a b : LinkedUnit}

/-- OrdinaryFunctionCreate can allocate a binding as well as an object.
Both rows survive every successful machine prefix. -/
abbrev HasRows (u : LinkedUnit) (s : State w) :=
  u.id+1 < s.heap.size ∧ u.id+1 < s.cells.size

/-- A prefix can establish that a read will succeed. It must still succeed
after the peer has changed its own region. -/
@[expose] def Available (u : LinkedUnit) (peer : Nat) (s : State w) : Prop :=
  ∀ n (t : State w), (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
    HasRows u t →
    action w n u t = .fuel ∨ ∃ z, action w n u t = .ok .normal z

/-- Execution can allocate new objects and bindings, but preserves all
existing cells. The cost and value may depend on the reached state. -/
@[expose] def Produces (s : State w) (env : Env) (e : Expr) :=
  ∃ (cost : Nat) (v : Val) (u : State w), Extends s u ∧
    ∀ k n, Machine.run (n+cost) (.expr env e, k) s = Machine.run n (.ret (.val v), k) u

/-- The expression equation gives a successful run with an empty continuation.
Extent preserves even empty rows, where preservation of old entries alone
would say nothing. -/
theorem sizedAfter {env : Env} {e : Expr} {cost : Nat} {v : Val} (size : Sized s) (keep : Extends s t)
    (run : ∀ k n, Machine.run (n+cost) (.expr env e, k) s = Machine.run n (.ret (.val v), k) t) :
    Sized t := by
  have ok : Machine.run (1+cost) (.expr env e, []) s = .ok (.val v) t := run [] 1
  have rows := (((Extent.all (1+cost)).run _).of_ok ok).regions
  have row {α : Type} {a b : Array α} (same : b.size = a.size)
      (present : (a[s.region]?).isSome) : (b[t.region]?).isSome := by
    obtain ⟨_, hit⟩ := Option.isSome_iff_exists.mp present
    rw [Array.getElem?_eq_getElem (by rw [keep.region, same]; exact (Array.getElem?_eq_some_iff.mp hit).1)]
    rfl
  exact ⟨row rows.1 size.1, row rows.2 size.2.1, keep.region ▸ size.2.2⟩

theorem closure {env : Env} {f : Func} (size : Sized s) : Produces s env (.func f) := by
  obtain ⟨v, t, made, _⟩ := total_makeFunc env f f.display s size
  have keep := makeFunc_keeps env f (Extends.refl s)
  rw [made] at keep
  exact ⟨1, v, t, keep, MachineClosureStep.expression made⟩

/-- Reads of cells outside the peer's region can use the actual values left
by the prefix. Allocation in the initializer may extend either row. -/
theorem availableAfter {env : Env} {x : Name} {dst : Addr} {kind : DeclKind} {id : Nat} {e : Expr}
    (linked : env.vars.lookup x = some dst)
    (live : ∀ t : State w, (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
      Writable kind dst t)
    (rhs : ∀ t : State w, (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
      Sized t → Produces t env e) :
    Available (id, .decl kind x e, env) peer s := by
  intro n t same ⟨heap, cells⟩
  let active := {t with region := id+1}
  change id+1 < t.heap.size at heap
  change id+1 < t.cells.size at cells
  have size : Sized active := by
    simp only [Sized, active, Array.getElem?_eq_getElem heap, Array.getElem?_eq_getElem cells,
      Option.isSome_some, Nat.succ_ne_zero, ne_eq, not_false_eq_true, and_self]
  obtain ⟨cost, v, u, keep, run⟩ := rhs active same size
  have ready : Writable kind dst u := by
    intro h
    obtain ⟨old, cell⟩ := live active same h
    exact ⟨old, keep.cells _ _ cell⟩
  simp only [action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, inRegion_result]
  rw [MachineDeclaration.complete run (store linked ready v)]
  by_cases h : n+2 < cost+3
  · rw [ite_eq_left h]; exact .inl rfl
  · rw [ite_eq_right h]; exact .inr ⟨_, rfl⟩

theorem available {env : Env} {x : Name} {dst : Addr} {kind : DeclKind} {id : Nat} {e : Expr}
    (linked : env.vars.lookup x = some dst)
    (live : ∀ t : State w, (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) →
      Writable kind dst t)
    (rhs : ∀ t : State w, Sized t → Produces t env e) :
    Available (id, .decl kind x e, env) peer s :=
  availableAfter linked live fun t _ => rhs t

private theorem outcomes (left : Confined w b.id a)
    (x : Available a b.id s) (y : Available b a.id s)
    (ha : HasRows a s) (hb : HasRows b s) (n : Nat) :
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
    obtain ⟨H, C, rfl, _⟩ := left n _ _ _ _ (Sees.refl rfl) done
    exact (State.cellAt_put {s with region := a.id+1} _ H C c).trans (ite_eq_right away)
  rcases y n v stable (by rwa [HasRows, (Extent.regions ran).1, (Extent.regions ran).2]) with out | ⟨t, second⟩
  · left; simp only [M.bind_apply, first, out]
  exact .inr ⟨v, t, first, second⟩

private theorem swap (left : Confined w b.id a) (right : Confined w a.id b)
    (diff : a.id ≠ b.id) {v : State w} (first : action w n a s = .ok .normal v)
    (second : action w n b v = .ok .normal t) :
    Machine.runUnits (n+2) [a,b] s = Machine.runUnits (n+2) [b,a] s := by
  obtain ⟨_, one, two⟩ := local_inRegion_commute diff (left n) (right n)
    (fun _ h => h) (fun _ h => h) _ _ _ _ _ first second
  change (action w n a >>= fun _ => action w n b >>= fun _ => pure ()) s =
    (action w n b >>= fun _ => action w n a >>= fun _ => pure ()) s
  rw [bind_of_ok first, bind_of_ok second, bind_of_ok one, bind_of_ok two]

theorem commute (left : Confined w b.id a) (right : Confined w a.id b) (diff : a.id ≠ b.id)
    (x : Available a b.id s) (y : Available b a.id s) (ha : HasRows a s) (hb : HasRows b s) (n : Nat) :
    Machine.runUnits (n+2) [a,b] s = Machine.runUnits (n+2) [b,a] s := by
  rcases outcomes left x y ha hb n with out | ⟨_, _, first, second⟩
  · rcases outcomes right y x hb ha n with out' | ⟨_, _, first, second⟩
    · exact out.trans out'.symm
    · exact (swap right left diff.symm first second).symm
  · exact swap left right diff first second

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) returning the same
value without changing the store in any state of this world. -/
theorem readOperand {r cost : Nat} {R : Addr → Prop} {env : Env} {e : Expr} {v : Val}
    (read : ∀ t : State w, MachineProjection.Reads t env e cost v) :
    MachineRegion.Operand w r R env e := by
  intro k _ cont m
  have run : (Machine.run m (.expr env e, k) : M w Ret) =
      Machine.run (m-cost) (.ret (.val v), k) :=
    funext fun t => MachineProjection.Reads.run (read t) k m
  rw [run]
  exact cont _ _

theorem confinedRead {id cost : Nat} {kind : DeclKind} {x : Name} {e : Expr}
    {env : Env} {dst : Addr} {v : Val} (found : env.vars.lookup x = some dst)
    (own : dst.region = id+1) (read : ∀ t : State w, MachineProjection.Reads t env e cost v) :
    Confined w peer (id, .decl kind x e, env) := by
  intro n
  refine MachineRegion.declaration (readOperand read) ?_ kind (n+2)
  intro c h
  rw [found] at h
  exact (Option.some.inj h) ▸ own

/-- [BindingInitialization](https://tc39.es/ecma262/#sec-runtime-semantics-bindinginitialization)
of a closed scalar writes only its own linked cell. Replay the exact
expression cost in every reached state, including short runs. In particular
a numeric `+` needs no general assumption about object conversion. -/
theorem closedDeclaration {id cost : Nat} {kind : DeclKind} {x : Name} {e : Expr}
    {env : Env} {dst : Addr} {v : Val}
    {P : (w : World) → State w → Prop}
    (live : ∀ {w} {s : State w}, P w s → ∀ t : State w,
      (∀ c : Addr, c.region ≠ peer+1 → t.cellAt c = s.cellAt c) → Writable kind dst t)
    (found : env.vars.lookup x = some dst) (own : dst.region = id+1)
    (read : ∀ w (t : State w), MachineProjection.Reads t env e cost v) :
    (∀ {w} {s : State w}, P w s → Available (id, .decl kind x e, env) peer s) ∧
      ∀ w, Confined w peer (id, .decl kind x e, env) := by
  constructor
  · intro w s reached
    exact available found (live reached) fun t _ => ⟨cost, v, t, Extends.refl _, read w t⟩
  · exact fun w => confinedRead found own (read w)

def closed? (ready : State World.probe) {P : (w : World) → State w → Prop}
    (lookup : MachineExchange.Lookup P) (peer : Nat) :
    (u : LinkedUnit) → Option (PLift ((∀ {w} {s : State w}, P w s → Available u peer s) ∧
      ∀ w, Confined w peer u))
  | (id, .decl kind x e, env) => do
    let some dst := (env.vars.lookup x).attach | none
    if ok : dst.val.region = id+1 then
      let rhs ← MachineReadBudget.closed? ready env e
      let ⟨live⟩ ← destination? lookup kind dst.val peer
      return ⟨closedDeclaration live dst.property ok rhs.run⟩
    else none
  | _ => none

/-- Only the binding table is fixed before the prefix. The reached
state includes the actual heap, jobs and world after a successful run. -/
@[expose] def Reached (ready : State World.probe) (pre : List LinkedUnit) (w : World) (s : State w) : Prop :=
  ∃ (start : State w) (n : Nat), start.cells = ready.cells ∧ Machine.runUnits n pre start = .ok () s

/-- Check extent at link time. A prefix that throws, violates a contract or
runs out of fuel never executes the exchanged units. -/
def step? (worlds : World → Prop) (ready : State World.probe)
    (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit)
    (check : ∀ u peer, Option (PLift (∀ w, worlds w → Confined w peer u ∧
      ∀ s, Reached ready pre w s → Available u peer s))) :
    Option (PLift (∀ w, worlds w → ∀ d n,
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  if ok : a.id ≠ b.id ∧ HasRows a ready ∧ HasRows b ready then
    let ⟨x⟩ ← check a b.id
    let ⟨y⟩ ← check b a.id
    return ⟨by
      intro w hw d n
      rw [MachineExchange.append, MachineExchange.append, M.bind_apply, M.bind_apply]
      cases ran : Machine.runUnits (n+2) pre (linkState w d ready) with
      | ok v t =>
        cases v
        have size (u : LinkedUnit) : HasRows u ready → HasRows u t := by
          rw [HasRows, HasRows, (Extent.regions ran).1, (Extent.regions ran).2]
          exact id
        have reached : Reached ready pre w t := ⟨_, _, rfl, ran⟩
        have same := commute (x w hw).1 (y w hw).1 ok.1 ((x w hw).2 t reached)
          ((y w hw).2 t reached) (size _ ok.2.1) (size _ ok.2.2) n
        change Machine.runUnits (n+2) ([a,b] ++ tail) t =
          Machine.runUnits (n+2) ([b,a] ++ tail) t
        simp only [MachineExchange.append, M.bind_apply, same]
      | _ => rfl⟩
  else none

end EsmSplit.Approaches.Operations.MachineUniform

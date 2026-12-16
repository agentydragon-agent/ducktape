module

public import Operations.MachineRegion
public import Operations.MachineSchedule
public import Operations.SharedPrefix

public section

namespace EsmSplit.Approaches.Operations.MachineUniform

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior OrderedMachine

variable {w : World} {u : LinkedUnit} {peer n : Nat} {s t : State w}

abbrev action (w : World) (n : Nat) (u : LinkedUnit) : M w Flow :=
  CoreJS.inRegion u.id (Machine.execStmt (n+8) u.env u.stmt)

abbrev Confined (peer : Nat) (u : LinkedUnit) :=
  ∀ w n, Local (u.id+1) (fun c => c.region ≠ peer+1)
    (Machine.execStmt (n+8) u.env u.stmt : M w Flow)

/-- Allocation grows a region, never the outer array of regions. -/
theorem extent (frame : Confined peer u) {f : Flow} (ok : action w n u s = .ok f t) :
    t.heap.size = s.heap.size := by
  obtain ⟨v, ran, rfl⟩ := inRegion_ok_state ok
  obtain ⟨H, C, rfl, _⟩ := frame w n _ _ _ _ (Sees.refl rfl) ran
  simp [State.put, Array.set!]

/-- Only successful prefixes need to preserve the allocation invariant. -/
def Preserves (pre : List LinkedUnit) : Prop :=
  ∀ w n (s t : State w), Machine.runUnits (n+8) pre s = .ok () t → t.heap.size = s.heap.size

/-- Membership, independent of execution order, suffices for extent. -/
def Frames (us : List LinkedUnit) : Prop := ∀ u ∈ us, Confined u.id u

theorem Frames.restrict {pre us : List LinkedUnit} (frames : Frames us) (sub : pre ⊆ us) :
    Frames pre := fun u h => frames u (sub h)

def frames? : (us : List LinkedUnit) → Option (PLift (Frames us))
  | [] => some ⟨by simp [Frames]⟩
  | u :: us => do
    let ⟨frame⟩ ← MachineRegion.confined? u.id u
    let ⟨rest⟩ ← frames? us
    return ⟨by
      intro v hv
      rcases List.mem_cons.mp hv with rfl | h
      · exact frame
      · exact rest v h⟩

theorem Frames.preserves {pre : List LinkedUnit} (frames : Frames pre) : Preserves pre := by
  induction pre with
  | nil => intro w n s t ok; cases ok; rfl
  | cons u us ih =>
    intro w n s t ok
    change (action w n u >>= fun _ => Machine.runUnits (n+8) us) s = _ at ok
    rw [M.bind_apply] at ok
    cases step : action w n u s with
    | ok f v =>
      rw [step] at ok
      have rest := ih fun a ha => frames a (List.mem_cons_of_mem _ ha)
      exact (rest w n v t ok).trans (extent (frames u List.mem_cons_self) step)
    | _ => rw [step] at ok; contradiction

def preserves? (pre : List LinkedUnit) (shared : Option (PLift (Frames pre)) := none) :
    Option (PLift (Preserves pre)) := do
  let ⟨frames⟩ ← shared <|> frames? pre
  return ⟨frames.preserves⟩

/-- No observable abrupt exit. Fuel exhaustion carries no partial state. -/
def Safe (u : LinkedUnit) : Prop :=
  ∀ w n (s : State w), u.id+1 < s.heap.size →
    action w n u s = .fuel ∨ ∃ t, action w n u s = .ok .normal t

private theorem safeDeclaration {env : Env} {x : Name} {dest : Addr} {kind : DeclKind}
    {id : Nat} {e : Expr} (lexical : kind ≠ .var) (found : env.vars.lookup x = some dest)
    (rhs : (∃ v, e.literalValue? = some v) ∨ (∃ cost o, array? e = some (cost, o))) :
    Safe (id, .decl kind x e, env) := by
  intro w n s size
  have done (v : Val) (m : Nat) (t : State w) :
      ∃ z, (Machine.run (m+3) (.ret (.val v), [.declStmt env kind x]) >>= Ret.flow?) t =
        .ok .normal z := by
    rw [SharedPrefix.finish]
    simp only [beq_iff_eq, lexical, ↓reduceIte, initVar, found]
    exact ⟨_, rfl⟩
  change id+1 < s.heap.size at size
  simp only [action, LinkedUnit.id, LinkedUnit.env, LinkedUnit.stmt, CoreJS.inRegion,
    modifyState, M.bind_apply]
  rcases rhs with ⟨v, lit⟩ | ⟨cost, o, arr⟩
  · rw [literal lit, (done v (n+3) _).choose_spec]
    exact .inr ⟨_, rfl⟩
  · rw [arrayDecl arr env kind x (n+6)]
    cases n+6-cost with
    | zero => exact .inl rfl
    | succ m =>
      have hit : ∃ a t, alloc o { s with region := id+1 } = .ok a t := by
        simp only [alloc, Array.getElem?_eq_getElem size]
        exact ⟨_, _, rfl⟩
      obtain ⟨a, t, ok⟩ := hit
      rw [arrayRun, bind_assoc, bind_of_ok ok]
      match m with
      | 0 => exact .inl rfl
      | m+1 =>
        have step : (Machine.run (m+1) (.ret (.val (.obj a)), [.declStmt env kind x]) : M w Ret) =
            (setCell dest (.obj a) >>= fun _ => Machine.run m (.ret (.flow .normal), [])) := by
          simp only [Machine.run, Config.stop?, Config.finished?, Config.pause?, Machine.step,
            resume, Ret.val?, pure_bind, beq_iff_eq, lexical, ↓reduceIte, initVar, found]
          rfl
        rw [step]
        cases m with
        | zero => exact .inl rfl
        | succ => exact .inr ⟨_, rfl⟩

/-- [ArrayAccumulation](https://tc39.es/ecma262/#sec-runtime-semantics-arrayaccumulation)
for literal elements and elisions only. A lexical declaration initializes
a linked binding; assignment to a live var could throw. -/
def safe? : (u : LinkedUnit) → Option (PLift (Safe u))
  | (_, .decl kind x e, env) => do
    if lexical : kind ≠ .var then
      match found : env.vars.lookup x with
      | some _ =>
        match lit : e.literalValue? with
        | some v => return ⟨safeDeclaration lexical found (.inl ⟨v, lit⟩)⟩
        | none =>
          match arr : array? e with
          | some (cost, o) => return ⟨safeDeclaration lexical found (.inr ⟨cost, o, arr⟩)⟩
          | none => none
      | none => none
    else none
  | _ => none

variable {a b : LinkedUnit}

private theorem outcomes (left : Confined b.id a) (x : Safe a) (y : Safe b)
    (ha : a.id+1 < s.heap.size) (hb : b.id+1 < s.heap.size) (n : Nat) :
    Machine.runUnits (n+8) [a,b] s = .fuel ∨
      ∃ v t, action w n a s = .ok .normal v ∧ action w n b v = .ok .normal t := by
  change (action w n a >>= fun _ => action w n b >>= fun _ => pure ()) s = .fuel ∨ _
  rcases x w n s ha with out | ⟨v, first⟩
  · left; simp only [M.bind_apply, out]
  rcases y w n v (by rwa [extent left first]) with out | ⟨t, second⟩
  · left; simp only [M.bind_apply, first, out]
  exact .inr ⟨v, t, first, second⟩

private theorem swap (left : Confined b.id a) (right : Confined a.id b)
    (diff : a.id ≠ b.id) {v : State w} (first : action w n a s = .ok .normal v)
    (second : action w n b v = .ok .normal t) :
    Machine.runUnits (n+8) [a,b] s = Machine.runUnits (n+8) [b,a] s := by
  obtain ⟨_, one, two⟩ := local_inRegion_commute diff (left w n) (right w n)
    (fun _ h => h) (fun _ h => h) _ _ _ _ _ first second
  change (action w n a >>= fun _ => action w n b >>= fun _ => pure ()) s =
    (action w n b >>= fun _ => action w n a >>= fun _ => pure ()) s
  rw [bind_of_ok first, bind_of_ok second, bind_of_ok one, bind_of_ok two]

theorem commute (left : Confined b.id a) (right : Confined a.id b) (diff : a.id ≠ b.id)
    (x : Safe a) (y : Safe b) (ha : a.id+1 < s.heap.size) (hb : b.id+1 < s.heap.size) (n : Nat) :
    Machine.runUnits (n+8) [a,b] s = Machine.runUnits (n+8) [b,a] s := by
  rcases outcomes left x y ha hb n with out | ⟨_, _, first, second⟩
  · rcases outcomes right y x hb ha n with out' | ⟨_, _, first, second⟩
    · exact out.trans out'.symm
    · exact (swap right left diff.symm first second).symm
  · exact swap left right diff first second

/-- Check extent at link time. A prefix that throws, violates a contract or
runs out of fuel never executes the exchanged units. -/
def step? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit) (tail : List LinkedUnit)
    (shared : Unit → Option (PLift (Frames pre)) := fun _ => none) :
    Option (PLift (∀ n, MachineFamily.EqualPrefix ready n (pre ++ a :: b :: tail)
      (pre ++ b :: a :: tail))) := do
  if ok : a.id ≠ b.id ∧ a.id+1 < ready.heap.size ∧ b.id+1 < ready.heap.size then
    let ⟨x⟩ ← safe? a
    let ⟨y⟩ ← safe? b
    let ⟨left⟩ ← MachineRegion.confined? b.id a
    let ⟨right⟩ ← MachineRegion.confined? a.id b
    let ⟨keeps⟩ ← preserves? pre (shared ())
    return ⟨by
      intro n w d
      rw [MachineExchange.append, MachineExchange.append, M.bind_apply, M.bind_apply]
      cases ran : Machine.runUnits (n+8) pre (linkState w d ready) with
      | ok v t =>
        have size : t.heap.size = ready.heap.size := keeps w n _ t ran
        have same := commute (s := t) left right ok.1 x y (size ▸ ok.2.1) (size ▸ ok.2.2) n
        change Machine.runUnits (n+8) ([a,b] ++ tail) t =
          Machine.runUnits (n+8) ([b,a] ++ tail) t
        simp only [MachineExchange.append, M.bind_apply, same]
      | _ => rfl⟩
  else none

end EsmSplit.Approaches.Operations.MachineUniform

module

public import Operations.MachineExchange
public import Operations.MachineRegion
public import Operations.OrderedExecution
public import EsmSplit.CoreJS.SuspendingFuel
import EsmSplit.CoreJS.MachineCallIsolation

public section

namespace EsmSplit.Approaches.Operations.MachineRegionExchange

open CoreJS CoreJS.Machine

abbrev rowAction (n : Nat) (u : LinkedUnit) : M w Flow :=
  CoreJS.inRegion u.id (Machine.execStmt n u.env u.stmt)

/-- In a state with an allocated heap region this row either exhausts its
budget or succeeds locally. Its peer cannot change the read bindings. -/
structure Row (w : World) (u : LinkedUnit) (peer : Nat) : Prop where
  frame : ∀ n, Local (u.id+1) (fun c => c.region ≠ peer+1)
    (Machine.execStmt n u.env u.stmt : M w Flow)
  completes : ∀ (n : Nat) (s : State w), u.id+1 < s.heap.size →
    ∃ (m : Nat) (f : Flow) (t : State w), n ≤ m ∧ rowAction m u s = .ok f t

private theorem Row.outcome (a : Row w u peer) (n : Nat) (s : State w)
    (fits : u.id+1 < s.heap.size) :
    rowAction n u s = .fuel ∨ ∃ f t, rowAction n u s = .ok f t ∧ t.heap.size = s.heap.size := by
  obtain ⟨m, f, t, le, ok⟩ := a.completes n s fits
  rcases Machine.Suspending.unitStep_le le u.id u.env u.stmt s with low | same
  · exact .inl low
  · have done := same.trans ok
    obtain ⟨H, C, rfl⟩ := (a.frame n).inRegion_put done
    exact .inr ⟨_, _, done, by simp [State.put]⟩

private theorem pairResult (a : Row w u v.id) (b : Row w v u.id) (n : Nat) (s : State w)
    (left : u.id+1 < s.heap.size) (right : v.id+1 < s.heap.size) :
    Machine.runUnits n [u,v] s = .fuel ∨
    ∃ f g t z, rowAction n u s = .ok f t ∧ rowAction n v t = .ok g z := by
  change ((rowAction n u >>= fun _ => rowAction n v >>= fun _ => pure ()) s = _) ∨ _
  rw [M.bind_apply]
  rcases a.outcome n s left with h | ⟨f,t,h,size⟩
  · simp [h]
  · rcases b.outcome n t (size ▸ right) with k | ⟨g,z,k,_⟩
    · simp [h, M.bind_apply, k]
    · exact .inr ⟨_,_,_,_,h,k⟩

/-- Locality transfers each successful pair, in either direction. Totality
up to fuel is essential: two unrelated model stops need not commute. -/
theorem commute (a : Row w u v.id) (b : Row w v u.id) (apart : u.id ≠ v.id)
    (s : State w) (left : u.id+1 < s.heap.size) (right : v.id+1 < s.heap.size) (n : Nat) :
    Machine.runUnits n [u,v] s = Machine.runUnits n [v,u] s := by
  have swap {i j : LinkedUnit} (x : Row w i j.id) (y : Row w j i.id) (diff : i.id ≠ j.id)
      {f g t z} (first : rowAction n i s = .ok f t) (second : rowAction n j t = .ok g z) :
      Machine.runUnits n [i,j] s = Machine.runUnits n [j,i] s := by
    obtain ⟨_, one, two⟩ := local_inRegion_commute diff (x.frame n) (y.frame n)
      (fun _ h => h) (fun _ h => h) s t z f g first second
    change ((rowAction n i >>= fun _ => rowAction n j >>= fun _ => pure ()) s) =
      ((rowAction n j >>= fun _ => rowAction n i >>= fun _ => pure ()) s)
    simp only [M.bind_apply, first, second, show rowAction n j s = _ from one,
      show rowAction n i _ = _ from two]
  rcases pairResult a b n s left right with l | ⟨_,_,_,_,first,second⟩
  · rcases pairResult b a n s right left with r | ⟨_,_,_,_,first,second⟩
    · exact l.trans r.symm
    · exact (swap b a apart.symm first second).symm
  · exact swap a b apart first second

/-- The existing literal array law supplies eventual completion for dense
and sparse arrays alike. The region and destination are from the linked row. -/
theorem literalArray {env : Env} {x : Name} {e : Expr} {o : Obj} {cost id peer : Nat} {dest : Addr}
    (array : OrderedMachine.array? e = some (cost,o)) (bound : env.vars.lookup x = some dest)
    (own : dest.region = id+1) (operand : MachineRegion.Operand w (id+1)
      (fun c => c.region ≠ peer+1) env e) : Row w (id,.decl .const x e,env) peer := by
  refine ⟨fun n => MachineRegion.declaration operand (fun c h => by
    rw [bound] at h; cases h; exact own) _ n, ?_⟩
  intro n s fits
  have inside : id+1 < s.heap.size := fits
  have run : ∃ t, Machine.execStmt (n+3+cost+2) env (.decl .const x e)
      {s with region := id+1} = .ok .normal t := by
    rw [OrderedMachine.arrayDecl array, Nat.add_sub_cancel]
    rw [OrderedMachine.arrayRun, bind_assoc]
    simp only [M.bind_apply, alloc, Array.getElem?_eq_getElem inside]
    change ∃ t, ((Next.over [] <$> guarded (do
      initVar env x (.obj ⟨id+1,s.heap[id+1].size⟩)
      give (.flow .normal))) >>= Machine.run (n+1) >>= Ret.flow?) _ = .ok .normal t
    simp only [initVar, bound]
    exact ⟨_, rfl⟩
  obtain ⟨t, ok⟩ := run
  exact ⟨_, _, _, by omega, inRegion_of ok⟩

private theorem elements {es : List Expr} {vs : List Val} (h : OrderedMachine.elements? es = some vs) :
    MachineRegion.Elements w r R env es := by
  induction es generalizing vs with
  | nil => exact MachineRegion.Elements.nil
  | cons e es ih =>
    simp only [OrderedMachine.elements?, bind, Option.bind_eq_some_iff, pure, Option.some.injEq] at h
    obtain ⟨v, lit, rest, tail, _⟩ := h
    exact MachineRegion.Elements.cons (by cases e <;> first | rfl | contradiction)
      (MachineRegion.Operand.literal lit) (ih tail)

private theorem arrayOperand {e : Expr} {cost : Nat} {o : Obj} (hit : OrderedMachine.array? e = some (cost,o)) :
    MachineRegion.Operand w r R env e := by
  unfold OrderedMachine.array? at hit
  split at hit
  all_goals try contradiction
  all_goals
    simp only [bind, Option.bind_eq_some_iff, pure, Option.some.injEq] at hit
    obtain ⟨vs, vals, _⟩ := hit
    first | exact MachineRegion.Operand.array (elements vals) none
          | exact MachineRegion.Operand.array (elements vals) (some _)

/-- Inspect the actual linked target and its expression using the existing
array and locality checks. No schedule is generated or replayed here. -/
def literalRow? (peer : Nat) : (u : LinkedUnit) → Option (PLift (∀ w, Row w u peer))
  | (id,.decl .const x e,env) => do
    let ⟨dest,bound⟩ ← (env.vars.lookup x).attach
    if own : dest.region = id+1 then
      let ⟨(cost,o),array⟩ ← (OrderedMachine.array? e).attach
      return ⟨fun _ => literalArray array bound own (arrayOperand array)⟩
    else none
  | _ => none

/-- Machine statements may allocate or call the host, but cannot resize the
outer table of allocation regions. Instantiate the existing machine frame
in a fresh region outside the source roots. -/
theorem prefixRegions {s t : State w} {pre : List LinkedUnit} {n : Nat}
    (ran : Machine.runUnits n pre s = .ok () t) : t.heap.size = s.heap.size := by
  induction pre generalizing s with
  | nil => cases ran; rfl
  | cons u us ih =>
    obtain ⟨_, _, first, rest⟩ := bind_ok ran
    obtain ⟨mid, done, rfl⟩ := inRegion_ok_state first
    let start := {s with region := u.id+1}
    obtain ⟨r, nz, outside, safe, access⟩ := existsUnusedRegion start u.env.nodes
    have away : Away r (fun _ => False) (fun node => node.addr.region ≠ r) :=
      ⟨fun _ h => h, fun _ _ h => h⟩
    have frames := machineFrames (W := w) (G := fun _ => True) n away
      (fun _ h => h.1) (fun _ h => h.1) (fun _ => Ne.symm nz)
    have statement := (frames.execute [] (by simp) (.stmt u.env u.stmt, []) ⟨safe, savedRoots_nil⟩).bind
      fun _ ok => ok.flow_frame
    have kept := (statement.preserves start access ⟨outside, trivial⟩).mapState fun _ h => h.regions.1
    change Machine.execStmt n u.env u.stmt start = .ok _ mid at done
    change (Machine.execStmt n u.env u.stmt start).StateOutcome (fun t => t.heap.size = start.heap.size) at kept
    rw [done] at kept
    exact (ih rest).trans kept

/-- The per-crossing callback only needs the allocation bounds at the
initial linked state, regardless of what the preceding async call does. -/
theorem afterPrefix {s t : State w} {pre : List LinkedUnit} {n : Nat}
    (a : Row w u v.id) (b : Row w v u.id) (apart : u.id ≠ v.id)
    (left : u.id+1 < s.heap.size) (right : v.id+1 < s.heap.size)
    (ran : Machine.runUnits n pre s = .ok () t) :
    Machine.runUnits n [u,v] t = Machine.runUnits n [v,u] t := by
  have size := prefixRegions ran
  exact commute a b apart t (size ▸ left) (size ▸ right) n

end EsmSplit.Approaches.Operations.MachineRegionExchange
end

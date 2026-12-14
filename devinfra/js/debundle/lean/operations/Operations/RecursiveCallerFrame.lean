module

public import Operations.RecursiveSourceFrame

public section

namespace EsmSplit.Approaches.Operations.RecursiveSource

open CoreJS LiveClosureSource

variable {W : World} {G : Nat → Prop} {r : Nat} {R : Addr → Prop}
    {cells : List (Option Addr)} {A : HeapNode → Prop}
    (away : Away r R A)
    (fresh : ∀ a : Addr, Runs G r a.region → A (.obj a) ∧ A (.cell a))
    (roots : ∀ i, A (.obj ⟨0, i⟩))
    {p : CallableReceiver.Plan} {tree : ModuleFiles.Readback}
    (source : Option (View p tree))

include away fresh roots

/-- Only a root call or the final binary conversion gets the recursive
dispatcher. Operands, arguments and getter dispatch keep their stock fuel. -/
theorem rhs_frame (fuel : Nat) (env : Env) (safe : Env.Safe A env) (e : Expr) :
    ReachFrame G r R cells A (SafeVal A) (rhs (call (W := W) source) fuel env e) := by
  cases fuel with
  | zero => exact reachFrame_fuel
  | succ n =>
    have prev := evaluatorFramesIn W away fresh roots n
    have eval := fun x => prev.expr cells env x safe
    have framed := call_frame (W := W) (cells := cells) away fresh roots source n
    have site := site_frame framed eval (fun es => prev.args cells env es safe)
      (reachFrame_getProp away (callFn n) (prev.call cells) (roots _) (roots _) roots)
      (fun x => (evaluatorFramesIn W away fresh roots (n + 1)).expr cells env x safe)
    cases e <;> simp only [rhs] <;> try exact site _
    case binary op a b =>
      exact (eval a).bind fun x hx => (eval b).bind fun y hy =>
        reachFrame_applyBinary away framed op x y hx hy

/-- Frame the actual initializer and binding write; every other statement
uses the ordinary evaluator, including a declaration at zero fuel. -/
theorem step_frame (fuel : Nat) (env : Env) (safe : Env.Safe A env) (st : CoreJS.Stmt) :
    ReachFrame G r R cells A (FlowSafe A) (step (call (W := W) source) fuel env st) := by
  unfold step
  split
  · rename_i n name e
    apply (rhs_frame away fresh roots source n env safe e).bind
    intro v hv
    exact (reachFrame_initVar away env name v safe hv).bind fun _ _ =>
      reachFrame_pure r R cells A Flow.normal (FlowSafe.normal A)
  · rename_i n name e
    cases n with
    | zero => exact reachFrame_fuel
    | succ n =>
      have prev := evaluatorFramesIn W away fresh roots n
      have site := site_frame (call_frame away fresh roots source n)
        (fun x => prev.expr cells env x safe) (fun es => prev.args cells env es safe)
        (reachFrame_getProp away (callFn n) (prev.call cells) (roots _) (roots _) roots)
        (fun x => (evaluatorFramesIn W away fresh roots (n+1)).expr cells env x safe) e
      exact site.bind fun v hv => (reachFrame_writeVar away env name v safe hv).bind fun _ _ =>
        reachFrame_pure r R cells A Flow.normal (FlowSafe.normal A)
  · exact (evaluatorFramesIn W away fresh roots _).stmt cells env _ safe

/-- A block changes allocation regions, so we track the rows and reads
across units without claiming a fixed current region. -/
structure Kept (r : Nat) (R : Addr → Prop) (s t : State W) : Prop where
  heap : t.heap[r]? = s.heap[r]?
  bindings : t.cells[r]? = s.cells[r]?
  reads : ∀ c, R c → t.cellAt c = s.cellAt c

/-- No state is invented for fuel or premise failures. -/
@[expose] def Retains (r : Nat) (R : Addr → Prop) (s : State W) {α : Type} : Res W α → Prop
  | .ok _ t | .throw _ t | .unknown _ t => Kept r R s t
  | .fuel | .violated _ => True

omit away fresh roots in
private theorem Retains.trans {s t : State W} {result : Res W Unit}
    (first : Kept r R s t) (rest : Retains r R t result) : Retains r R s result := by
  cases result <;> try trivial
  all_goals
    change Kept _ _ _ _ at rest ⊢
    exact ⟨rest.heap.trans first.heap, rest.bindings.trans first.bindings,
      fun c h => (rest.reads c h).trans (first.reads c h)⟩

/-- Block-level facts at the actual entry state. Replacement commutes
with the whole result, including the region retained on abrupt exits. -/
structure BlockFrame (r : Nat) (R : Addr → Prop) (cells : List (Option Addr))
    (A : HeapNode → Prop) {α : Type} (m : M W α) (s : State W) : Prop where
  replace : ∀ H C, m (s.put r H C) = (m s).put r H C
  retains : Retains r R s (m s)
  accessible : (m s).Accessible cells A (fun _ => True)

omit away fresh roots in
private theorem unit_frame {id : Nat} {s : State W} {m : M W Flow}
    (frame : ReachFrame G r R cells A (FlowSafe A) m)
    (runs : Runs G r (id + 1)) (access : Access cells A s) :
    BlockFrame r R cells A (inRegion id m) s := by
  have atUnit := access.withRegion (id + 1)
  have hp := frame.preserves _ atUnit runs
  have ha := frame.accessible _ atUnit runs
  constructor
  · intro H C
    rw [inRegion_result, inRegion_result]
    have replaced : ({ s.put r H C with region := id + 1 } : State W) =
        { s with region := id + 1 }.put r H C := rfl
    rw [replaced, frame.replace _ H C atUnit runs]
    cases m { s with region := id + 1 } <;> rfl
  · rw [inRegion_result]
    cases h : m { s with region := id + 1 } <;> rw [h] at hp <;> try trivial
    all_goals exact ⟨hp.heap, hp.cells, hp.reads⟩
  · rw [inRegion_result]
    cases h : m { s with region := id + 1 } <;> rw [h] at ha <;> try exact ha
    exact ⟨trivial, ha.2.withRegion 0⟩

omit away fresh roots in
private theorem BlockFrame.thenUnits {m : M W Flow} {tail : M W Unit} {s : State W}
    (first : BlockFrame r R cells A m s)
    (later : ∀ t, Access cells A t → BlockFrame r R cells A tail t) :
    BlockFrame r R cells A (m >>= fun _ => tail) s := by
  have ha := first.accessible
  have hp := first.retains
  constructor
  · intro H C
    rw [M.bind_apply, M.bind_apply, first.replace]
    cases h : m s <;> try rfl
    rw [h] at ha
    exact (later _ ha.2).replace H C
  · rw [M.bind_apply]
    cases h : m s <;> rw [h] at hp ha <;> try exact hp
    exact Retains.trans hp (later _ ha.2).retains
  · rw [M.bind_apply]
    cases h : m s <;> rw [h] at ha <;> try exact ha
    exact (later _ ha.2).accessible

/-- A block need only admit allocations in its own unit regions. All
linked environments must be inside the same closed entry envelope. -/
theorem units_frame (fuel : Nat) (us : List LinkedUnit)
    (scope : ∀ u ∈ us, Runs G r (u.1 + 1) ∧ Env.Safe A u.2.2)
    (s : State W) (access : Access cells A s) :
    BlockFrame r R cells A (units (call source) fuel us) s := by
  induction us generalizing s with
  | nil => exact ⟨fun _ _ => rfl, ⟨rfl, rfl, fun _ _ => rfl⟩, trivial, access⟩
  | cons u us ih =>
    obtain ⟨id, st, env⟩ := u
    obtain ⟨runs, safe⟩ := scope _ List.mem_cons_self
    rw [units]
    exact (unit_frame (step_frame away fresh roots source fuel env safe st) runs access).thenUnits
      (ih fun v h => scope v (List.mem_cons_of_mem _ h))

end EsmSplit.Approaches.Operations.RecursiveSource

end

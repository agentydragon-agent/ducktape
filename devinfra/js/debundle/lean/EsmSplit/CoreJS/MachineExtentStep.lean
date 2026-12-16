module

public import EsmSplit.CoreJS.MachineExtent

public section

namespace CoreJS.Machine.Extent

variable {W : World} {α β : Type}

/-- The operation boundaries used by the machine. These hypotheses concern
all outcomes of the operations, including throws during iterator closing. -/
structure StepEffects (h : Hooks W) : Prop where
  iterator : ∀ v, Extent (getIterator h.call v)
  next : ∀ c read, Extent (iteratorStep h.call c read)
  close : ∀ {α : Type} c (result : Except Val α), Extent (iteratorClose h.call c result)
  collect : ∀ c, Extent (collectIterator h.call h.fuel c)
  hand : ∀ v, Extent (toW v : M W WVal)
  parents : ∀ base, Extent (classParents h.call base)
  get : ∀ x k, Extent (getProp h.call x k)
  superGet : ∀ home this k, Extent (getSuperProp h.call home this k)
  has : ∀ k x, Extent (hasProp k x : M W Val)
  delete : ∀ x k, Extent (deleteProp x k : M W Val)
  read : ∀ env ref, Extent (getRef h.call env ref)
  put : ∀ env ref v, Extent (putRef h.call env ref v)
  binary : ∀ op x y, Extent (applyBinary h.call op x y)
  primitive : ∀ p args, Extent (prim h.call p args)
  spread : ∀ a excluded v, Extent (copySpread h.call a excluded v)
  define : ∀ a k d, Extent (defineOwn a k d : M W Unit)

private theorem option {f : α → M W β} {m : M W β} (x : Option α)
    (empty : Extent m) (some : ∀ a, Extent (f a)) : Extent (x.elim m f) := by
  cases x with
  | none => exact empty
  | some a => exact some a

private theorem declarations (env : Env) (bs : List (Name × Binding)) :
    Extent (declare env bs : M W Env) := by
  unfold declare
  exact (newCells bs).bind fun _ => pure _

/-- [CatchClause Evaluation](https://tc39.es/ecma262/#sec-try-statement-runtime-semantics-evaluation)
allocates a catch binding; [IteratorClose](https://tc39.es/ecma262/#sec-iteratorclose)
can call user code while unwinding a destructuring pattern or a for-of loop. -/
theorem unwindFrame {h : Hooks W} (effects : StepEffects h) (v : Val) (f : Frame) :
    Extent (unwind h v f) := by
  cases f <;> simp only [unwind] <;>
    repeat' first | extent_step | with_reducible exact declarations _ _ | with_reducible exact effects.close _ _

private theorem initialized (a : Addr) (f : Obj → Obj) : Extent (initializeObj a f : M W Unit) := by
  intro s
  unfold initializeObj
  split
  · exact (modifyObj a f) s
  · exact ⟨rfl, rfl⟩

private theorem initBinding (env : Env) (x : Name) (v : Val) : Extent (initVar env x v : M W Unit) := by
  unfold initVar
  repeat' extent_step

private theorem write (env : Env) (x : Name) (v : Val) : Extent (writeVar env x v : M W Unit) := by
  unfold writeVar
  repeat' extent_step

private theorem function (env : Env) (f : Func) (d : DisplayName) :
    Extent (makeFunc env f d : M W Val) := by
  unfold makeFunc selfScope addPrototype initSelf
  repeat' first
    | extent_step
    | with_reducible exact declarations _ _
    | with_reducible exact initialized _ _
    | with_reducible exact initBinding _ _ _

private theorem block (env : Env) (ss : List Stmt) : Extent (enterBlock env ss : M W Env) := by
  unfold enterBlock
  refine (declarations _ _).bind fun scope => bind ?_ (fun _ => pure _)
  generalize funDecls ss = fs
  induction fs with
  | nil => exact pure _
  | cons f fs ih =>
    exact ((function scope f f.display).bind fun v => initBinding scope f.name v).bind fun _ => ih

private theorem closures (code : Nat) (cells : List (Option Addr)) (env : Env)
    (decls : List (Name × DeclKind)) (fns : List (String × Nat × Bool)) (part : Nat) :
    Extent (initClosures code cells env decls fns part : M W Unit) := by
  induction decls generalizing fns part with
  | nil => cases fns <;> simp only [initClosures] <;> extent_step
  | cons decl ds ih =>
    cases fns <;> simp only [initClosures, makeOpaque, addPrototype] <;>
      repeat' first
        | extent_step
        | with_reducible exact initialized _ _
        | with_reducible exact initBinding _ _ _
        | with_reducible exact write _ _ _
        | with_reducible exact ih _ _

theorem enterControl {h : Hooks W} (effects : StepEffects h)
    (talk : ∀ code cells told, Extent (h.converse code cells told)) (c : Control) :
    Extent (enter h c) := by
  unfold enter
  split <;> (try simp only [baseClassStart, selfScope]) <;>
      repeat' first
        | extent_step
        | with_reducible exact readVar _ _
        | with_reducible exact function _ _ _
        | with_reducible exact declarations _ _
        | with_reducible exact initialized _ _
        | with_reducible exact effects.iterator _
        | with_reducible exact effects.next _ _
        | with_reducible exact effects.close _ _
        | with_reducible exact effects.collect _
        | with_reducible exact effects.hand _
        | with_reducible exact talk _ _ _
        | with_reducible exact block _ _
        | with_reducible exact initBinding _ _ _
        | with_reducible exact write _ _ _
        | with_reducible exact closures _ _ _ _ _ _
        | with_reducible refine option _ ?_ (fun _ => ?_)

private theorem staticFields {h : Hooks W} (effects : StepEffects h)
    (expr : ∀ env e, Extent (h.expr env e)) (env : Env) (a : Addr)
    (fields : List (Option PropertyKey × Expr)) :
    Extent (evalStaticInitializers (h.expr env) a fields) := by
  induction fields with
  | nil => exact pure _
  | cons field fields ih =>
    rcases field with ⟨k, e⟩
    rw [evalStaticInitializers]
    refine (expr _ _).bind fun v => bind ?_ fun _ => ih
    cases k with
    | some key => exact effects.define _ _ _
    | none => exact pure _

private theorem valResult (r : Ret) : Extent (r.val? : M W Val) := by
  cases r <;> simp only [Ret.val?] <;> extent_step

theorem resumeFrame {h : Hooks W} (effects : StepEffects h)
    (call : ∀ f this args, Extent (h.call f this args))
    (construct : ∀ target f args, Extent (h.construct target f args))
    (expr : ∀ env e, Extent (h.expr env e)) (r : Ret) (f : Frame) :
    Extent (resume h r f) := by
  have vals : Extent (r.vals? : M W (List Val)) := by cases r <;> simp only [Ret.vals?] <;> extent_step
  have ref : Extent (r.ref? : M W Ref) := by cases r <;> simp only [Ret.ref?] <;> extent_step
  have unit : Extent (r.unit? : M W Unit) := by cases r <;> simp only [Ret.unit?] <;> extent_step
  have flow : Extent (r.flow? : M W Flow) := by cases r <;> simp only [Ret.flow?] <;> extent_step
  have keys : Extent (r.keys? : M W (List (Bool × PropertyKey))) := by
    cases r <;> simp only [Ret.keys?] <;> extent_step
  cases f <;> simp only [resume] <;>
    (try simp only [baseClassFinish, derivedClassStart, derivedClassFinish, initSelf, loopAdvance,
      copyBindings, iteratorValues, createData, toKey, makeClassMethod]) <;>
    repeat' first
      | extent_step
      | with_reducible exact valResult _
      | with_reducible assumption
      | with_reducible exact call _ _ _
      | with_reducible exact construct _ _ _
      | with_reducible exact effects.get _ _
      | with_reducible exact effects.superGet _ _ _
      | with_reducible exact effects.has _ _
      | with_reducible exact effects.delete _ _
      | with_reducible exact effects.read _ _
      | with_reducible exact effects.put _ _ _
      | with_reducible exact effects.binary _ _ _
      | with_reducible exact effects.primitive _ _
      | with_reducible exact effects.spread _ _ _
      | with_reducible exact effects.parents _
      | with_reducible exact effects.define _ _ _
      | with_reducible exact effects.iterator _
      | with_reducible exact effects.close _ _
      | with_reducible exact effects.collect _
      | with_reducible exact staticFields effects expr _ _ _
      | with_reducible exact initialized _ _
      | with_reducible exact declarations _ _
      | with_reducible exact initBinding _ _ _
      | with_reducible exact write _ _ _
      | with_reducible exact function _ _ _

/-- Running a class initializer uses the same smaller bound as a call.
The expression must return a value before its enclosing frame can resume. -/
theorem advance (operations : ∀ n, Runners W n → StepEffects (hooks W n))
    (n : Nat) (ih : Runners W n) (c : Config) : Extent (Machine.step (hooks W n) c) := by
  have effects := operations n ih
  exact step (enterControl effects ih.converse)
    (resumeFrame effects ih.call ih.construct (fun env e =>
      (ih.run (.expr env e, [])).bind valResult)) (unwindFrame effects) c

end CoreJS.Machine.Extent

end

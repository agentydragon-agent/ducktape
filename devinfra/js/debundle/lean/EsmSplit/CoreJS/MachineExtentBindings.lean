module

public import EsmSplit.CoreJS.MachineExtent
public import EsmSplit.CoreJS.Runtime.FunctionOps

@[expose] public section

namespace CoreJS.Machine.Extent

variable {W : World}

/-- Declaring bindings allocates only in the current region. -/
theorem declare (env : Env) (bindings : List (Name × Binding)) :
    Extent (CoreJS.declare env bindings : M W Env) := by
  unfold CoreJS.declare
  repeat' first
  | with_reducible exact CoreJS.Machine.Extent.newCells _
  | extent_step

/-- Initializing a declared binding updates a cell in place, or stops without
changing the region arrays if the binding is absent. -/
theorem initVar (env : Env) (name : Name) (value : Val) :
    Extent (CoreJS.initVar env name value : M W Unit) := by
  unfold CoreJS.initVar
  repeat' extent_step

/-- Installing data on a just-allocated object changes a row in place. -/
theorem initializeObj (addr : Addr) (update : Obj → Obj) :
    Extent (CoreJS.initializeObj addr update : M W Unit) := by
  intro s
  unfold CoreJS.initializeObj
  split
  · exact CoreJS.Machine.Extent.modifyObj addr update s
  · exact unchanged rfl rfl

/-- Repeated monadic setup actions preserve extent when each member does. -/
theorem forM {α : Type} (values : List α) (action : α → M W PUnit)
    (step : ∀ x ∈ values, Extent (action x)) : Extent (values.forM action) := by
  induction values with
  | nil => exact CoreJS.Machine.Extent.pure PUnit.unit
  | cons x xs ih =>
    exact (step x List.mem_cons_self).bind fun _ =>
      ih (fun y hy => step y (List.mem_cons_of_mem _ hy))

/-- Function objects and any own prototype are allocated in the active
region; closure setup never adds or removes a region. -/
theorem makeFunc (env : Env) (f : Func) (displayName : DisplayName := f.display) :
    Extent (CoreJS.makeFunc env f displayName : M W Val) := by
  unfold CoreJS.makeFunc CoreJS.selfScope CoreJS.addPrototype CoreJS.initSelf
  repeat' first
  | with_reducible exact CoreJS.Machine.Extent.declare _ _
  | with_reducible exact CoreJS.Machine.Extent.initializeObj _ _
  | with_reducible exact CoreJS.Machine.Extent.initVar _ _ _
  | extent_step

/-- A function declaration creates its closure and initializes its binding. -/
theorem initializeFunction (env : Env) (f : Func) :
    Extent (do
      let value ← CoreJS.makeFunc env f
      CoreJS.initVar env f.name value : M W Unit) := by
  exact (makeFunc env f).bind fun value => initVar env f.name value

/-- Initializing all function declarations in a block preserves the region
counts, including the closure objects and their optional prototypes. -/
theorem initializeFunctions (env : Env) (body : List Stmt) :
    Extent (((funDecls body).forM fun f => do
      CoreJS.initVar env f.name (← (CoreJS.makeFunc env f : M W Val)) : M W PUnit)) := by
  exact forM (W := W) (funDecls body) _ (by
    intro f _
    exact (makeFunc env f).bind fun value => initVar env f.name value)

/-- Entering a block declares its lexical bindings and initializes its
function declarations without changing the heap or cell region counts. -/
theorem enterBlock (env : Env) (body : List Stmt) :
    Extent (CoreJS.enterBlock env body : M W Env) := by
  unfold CoreJS.enterBlock
  repeat' first
  | with_reducible exact CoreJS.Machine.Extent.declare _ _
  | with_reducible exact CoreJS.Machine.Extent.initializeFunctions _ _
  | extent_step

/-- The strict arguments object is allocated in the active heap region when
the function body resolves `arguments`. -/
theorem strictArgumentsBindings (f : Func) (args : List Val) :
    Extent (CoreJS.strictArgumentsBindings f args : M W (List (Name × Binding))) := by
  unfold CoreJS.strictArgumentsBindings
  repeat' extent_step

/-- Rest parameter packing allocates its array in the current heap region;
ordinary parameter binding setup is pure. -/
theorem parameterBindings (f : Func) (args : List Val) :
    Extent (CoreJS.parameterBindings f args : M W (List (Name × Binding))) := by
  unfold CoreJS.parameterBindings
  repeat' extent_step

/-- Entering a function creates parameter, var, implicit, and body scopes in
the active regions. Allocation can grow rows but preserves both region counts. -/
theorem enterFunction (f : Func) (closed : Env) (this : Val) (args : List Val)
    (newTarget : Val := .undef) :
    Extent (CoreJS.enterFunction f closed this args newTarget : M W Env) := by
  unfold CoreJS.enterFunction
  repeat' first
  | with_reducible exact CoreJS.Machine.Extent.strictArgumentsBindings _ _
  | with_reducible exact CoreJS.Machine.Extent.parameterBindings _ _
  | with_reducible exact CoreJS.Machine.Extent.declare _ _
  | with_reducible exact CoreJS.Machine.Extent.enterBlock _ _
  | extent_step

end CoreJS.Machine.Extent

end

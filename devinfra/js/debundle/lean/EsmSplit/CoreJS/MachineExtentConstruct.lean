module

public import EsmSplit.CoreJS.MachineExtentConstructHost

public section

namespace CoreJS.Machine.Extent

variable {W : World} {n : Nat}

private theorem parent (ih : Runners W n) (target : Val) (proto : Option Addr) (args : List Val) :
    Extent (constructParent (Machine.construct n target) proto args : M W Val) := by
  unfold constructParent isConstructor
  repeat' first | with_reducible exact ih.construct _ _ _ | extent_step

private theorem superArgs (ih : Runners W n) (env : Env) (args : List Val) (sup : SuperCall) :
    Extent (evalSuperArguments (fun es => Machine.run n (.args env es, []) >>= Ret.vals?)
      env args sup : M W (List Val)) := by
  cases sup <;> simp only [evalSuperArguments, forwardFreshArguments]
  repeat' first
    | with_reducible exact ih.run _
    | with_reducible exact readVar _ _
    | with_reducible exact nativeNext _
    | extent_step
  all_goals unfold Ret.vals?; repeat' extent_step

private theorem directObject (callee : Addr) (args : List Val) :
    Extent (constructDirectObject callee args : M W Val) := by
  unfold constructDirectObject
  repeat' first | extent_step | dsimp only
  intro s
  unfold objectIdentity
  split <;> exact unchanged rfl rfl

private theorem host (ih : Runners W n) (convert : ∀ v, Extent (toW v : M W WVal))
    (name : String) (target : Val) (args : List Val) :
    Extent (hostNew (Machine.converse n) name target args : M W Val) := by
  unfold hostNew hostConstructed
  repeat' first
    | with_reducible exact convert _
    | with_reducible exact mapM convert _
    | with_reducible exact ih.converse _ _ _
    | extent_step

/-- One tick of ECMAScript function
[`[[Construct]]`](https://tc39.es/ecma262/#sec-ecmascript-function-objects-construct-argumentslist-newtarget)
and the modeled host dispatch. The original new target survives superclass
construction; evaluating arguments, fields, bodies and prototype getters
can change state or complete abruptly. -/
theorem Runners.construct_succ (ih : Runners W n)
    (get : ∀ base key, Extent (CoreJS.getProp (Machine.call n) base key : M W Val))
    (enter : ∀ f closed receiver args target,
      Extent (CoreJS.enterFunction f closed receiver args target : M W Env))
    (convert : ∀ v, Extent (toW v : M W WVal))
    (target callee : Val) (args : List Val) :
    Extent (Machine.construct (n + 1) target callee args : M W Val) := by
  unfold Machine.construct dispatchConstruct initDerivedFields constructCollectionParent initCapturedReceiver initVar
    constructorReceiver constructorProto baseConstructorResult
  repeat' first
    | with_reducible exact ih.run _
    | with_reducible exact ih.converse _ _ _
    | with_reducible exact enter _ _ _ _ _
    | with_reducible exact get _ _
    | with_reducible exact parent ih _ _ _
    | with_reducible exact superArgs ih _ _ _
    | with_reducible exact convert _
    | with_reducible exact mapM convert _
    | with_reducible exact host ih convert _ _ _
    | with_reducible refine constructHost ?_ _ _ _
    | with_reducible exact directObject _ _
    | extent_step
    | dsimp only
  all_goals first | unfold Ret.flow? | unfold Ret.unit?
  all_goals repeat' extent_step

end CoreJS.Machine.Extent

end

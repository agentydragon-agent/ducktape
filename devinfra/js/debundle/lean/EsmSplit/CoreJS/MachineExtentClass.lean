module

public import EsmSplit.CoreJS.MachineExtentProperty

public section

namespace CoreJS.Machine.Extent

variable {W : World}

/-- [IsConstructor](https://tc39.es/ecma262/#sec-isconstructor) in the modeled
realm checks the evaluated value, including aliases of host constructors. -/
theorem isConstructor (v : Val) : Extent (CoreJS.isConstructor v : M W Bool) := by
  unfold CoreJS.isConstructor
  repeat' extent_step

private theorem finishParents (base : Val) (parent : Option Addr) :
    Extent (finishClassParents base parent : M W (Addr × Option Addr)) := by
  unfold finishClassParents
  repeat' extent_step

private theorem result (v : Val) {next : M W Val} (keep : Extent next) :
    Extent (primitiveResult v next) := by
  unfold primitiveResult
  repeat' first | exact keep | extent_step

variable {call : Call W} (calls : ∀ f receiver args, Extent (call f receiver args))

include calls

/-- [ClassDefinitionEvaluation](https://tc39.es/ecma262/#sec-runtime-semantics-classdefinitionevaluation):
non-null heritage checks constructor capability before Get of "prototype".
The getter can mutate the heap or throw. -/
theorem classParents (base : Val) : Extent (CoreJS.classParents call base) := by
  unfold CoreJS.classParents
  split
  · extent_step
  · unfold classParentsNonNull
    repeat' first
      | with_reducible exact isConstructor _
      | with_reducible exact getProp calls _ _
      | with_reducible exact finishParents _ _
      | extent_step

/-- One [OrdinaryToPrimitive](https://tc39.es/ecma262/#sec-ordinarytoprimitive)
lookup and optional call. The fallback starts in the state left by that call. -/
theorem ordinaryPrimitiveStep (a : Addr) (name : String) {next : M W Val} (keep : Extent next) :
    Extent (CoreJS.ordinaryPrimitiveStep call a name next) := by
  unfold CoreJS.ordinaryPrimitiveStep
  repeat' first
    | with_reducible exact getOrdinaryFromWith calls _ _ _
    | with_reducible exact calls _ _ _
    | with_reducible exact result _ keep
    | with_reducible exact keep
    | extent_step

/-- [ToPrimitive](https://tc39.es/ecma262/#sec-toprimitive) with the default
hint. Only an absent exotic method selects the ordinary conversion sequence. -/
theorem defaultPrimitive (v : Val) : Extent (CoreJS.defaultPrimitive call v) := by
  unfold CoreJS.defaultPrimitive conversionFailure
  repeat' first
    | with_reducible exact getOrdinaryFromWith calls _ _ _
    | with_reducible exact calls _ _ _
    | with_reducible refine ordinaryPrimitiveStep calls _ _ ?_
    | with_reducible refine result _ ?_
    | extent_step

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
converts the left operand before the right for object addition. -/
theorem applyBinary (op : BinOp) (x y : Val) : Extent (CoreJS.applyBinary call op x y) := by
  unfold CoreJS.applyBinary
  repeat' first | with_reducible exact defaultPrimitive calls _ | extent_step

end CoreJS.Machine.Extent

end

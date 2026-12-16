module

public import EsmSplit.CoreJS.Runtime.ECMAScript.RegExp.Operations
public import EsmSplit.CoreJS.Runtime.FunctionOps

@[expose] public section

namespace CoreJS.RegExpFactory

variable {w : World}

/-- [EvaluateNew](https://tc39.es/ecma262/#sec-evaluatenew) with one
parameter as the pattern and an unshadowed global constructor reference.
Resolving the binding to the intrinsic requires separate host evidence. -/
def body (p : Name) : Expr :=
  .new (.prim (.globalRef "RegExp") []) [.var p]

def factory (label : DisplayName) (self : Bool) (p : Name) (site : Option (Nat × Nat)) : Func :=
  .mk label .normal self [p] [.ret (body p)] site

/-- [FunctionDeclarationInstantiation](https://tc39.es/ecma262/#sec-functiondeclarationinstantiation)
for a strict ordinary function that returns this expression. The two
side conditions exclude extra bindings in the modeled activation. -/
theorem enter (closed : Env) (label : DisplayName) (self : Bool) (p : Name)
    (site : Option (Nat × Nat)) (text : JSString)
    (noArgs : "arguments" ∉ freeStmts [.ret (body p)])
    (noTarget : newTargetName ∉ freeStmts [.ret (body p)]) :
    enterFunction (W := w) (factory label self p site) closed .undef [.str text] =
      (newCell { value := some (.str text), mutable := true } >>= fun c =>
        pure { closed with this := .undef, vars := (p, c) :: closed.vars }) := by
  simp [factory, enterFunction, enterBlock, strictArgumentsBindings, newTargetBindings, noArgs, noTarget,
    parameterBindings, fixedParameterBindings, declare, varNamesOf, Stmt.varNames,
    lexDecls, funDecls, newCells, pure_bind, Func.kind, Func.params, Func.body, FuncKind.isArrow]

/-- The call allocates its parameter cell before the fresh RegExp
object. Direct construction has no parameter allocation. -/
def allocate (text : JSString) (data : RegExpData) : M w Val := do
  let _ ← newCell { value := some (.str text), mutable := true }
  let a ← alloc (regexpObject data)
  pure (.obj a)

end CoreJS.RegExpFactory

end

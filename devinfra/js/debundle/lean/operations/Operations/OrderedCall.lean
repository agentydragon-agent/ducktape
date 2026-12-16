module

public import Operations.MachineScopeCall

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedCall

open CoreJS MachineScope

variable {w : World} {e e' : Env}

open OrderedGlobalRead (Immediate)

private theorem direct {f : Expr} {args : List Expr}
    (callee : Immediate e e' f)
    (argv : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x) :
    SameExpr w e e' (.call f args) := by
  refine SameExpr.call (fun ret => callee.eval ret) ?_
  rcases argv with rfl | ⟨x, rfl, same⟩
  · exact SameArgs.nil
  · exact SameArgs.cons (fun ret => Immediate.eval (.named same) ret) SameArgs.nil

theorem declaration {x f : Name} {args : List Expr}
    (dest : e.vars.lookup x = e'.vars.lookup x)
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (argv : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x)
    (kind : DeclKind) (n : Nat) :
    (Machine.execStmt (n+2) e (.decl kind x (.call (.var f) args)) : M w Flow) =
      Machine.execStmt (n+2) e' (.decl kind x (.call (.var f) args)) :=
  OrderedGlobalRead.initializeDecl dest kind n (direct (.named callee) argv)

end EsmSplit.Approaches.Operations.OrderedCall

end

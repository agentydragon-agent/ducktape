module

public import EsmSplit.CoreJS.Machine

@[expose] public section

namespace CoreJS.ModelTest

variable {W : World}

/-- Run an expression through the machine's statement control path. The
synthetic return exposes its value to a focused expression test; this does
not replace full linked-program or job-drain tests. -/
def runExpr (fuel : Nat) (env : Env) (expr : Expr) : M W Flow :=
  Machine.execStmt fuel env (.ret expr)

end CoreJS.ModelTest

end

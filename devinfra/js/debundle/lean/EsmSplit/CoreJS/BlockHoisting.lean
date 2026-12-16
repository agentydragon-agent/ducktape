module

public import EsmSplit.CoreJS.Machine

public section

namespace CoreJS.BlockHoisting

/-- A module block contributes only its hoisted names to the linker's frame.
The block's lexical names will instead be allocated when execution reaches it. -/
theorem bindings (body : List Stmt) :
    (Stmt.block body).bindings =
      (varNamesOf body).eraseDups.map fun x => (x, ⟨some .undef, true⟩) := by
  simp [Stmt.bindings, varNamesOf, Stmt.varNames, lexDecls]

/-- [BlockDeclarationInstantiation](https://tc39.es/ecma262/#sec-blockdeclarationinstantiation)
creates no lexical binding for a lone `var`. Entering the block, its statement
list and the declaration brings the initializer to the original environment.
Keep the empty remainder frame: it takes time to unwind and a pause can save it. -/
theorem singleVar {W : World} (env : Env) (s : State W) (fuel : Nat) (x : Name) (init : Expr)
    (k : List Machine.Frame) :
    Machine.run (fuel + 3) (.stmt env (.block [.decl .var x init]), k) s =
      Machine.run fuel (.expr env init, .declStmt env .var x :: .stmtsRest env [] :: k) s := by
  rfl

end CoreJS.BlockHoisting

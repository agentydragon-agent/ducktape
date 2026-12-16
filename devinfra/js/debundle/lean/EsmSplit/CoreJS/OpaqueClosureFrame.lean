module

public import EsmSplit.CoreJS.InitClosuresFrame
public import EsmSplit.CoreJS.InvocationFrame
public import EsmSplit.CoreJS.StatementFrame

@[expose] public section

/-! Frame opaque closure allocation and entering opaque module statements. -/

namespace CoreJS

variable {W : World}

theorem execOpaque_reachFrame_step {r R cells A n} (away : Away r R A)
    (objects : ∀ a : Addr, Runs G r a.region → A (.obj a)) (objectRoot : A (.obj objectProto))
    (functionRoot : A (.obj functionProto))
    (conversation :
      ∀ code inner told,
        (∀ a, some a ∈ inner → A (.cell a)) →
          ReachFrame G r R inner A (SafeVal A) (converse n code inner told : M W Val))
    (env : Env) (code : Nat) (decls : List (Name × DeclKind)) (funs : List OpaqueHoist)
    (free : List Name) (action : OpaqueRun) (safe : Env.Safe A env) :
    ReachFrame G r R cells A (FlowSafe A)
      (execStmt (n + 1) env (.opaque code decls funs free action) : M W Flow) := by
  have roots := opaqueCells_nodes safe decls funs free
  have normal := reachFrame_pure (W := W) (G := G) r R cells A Flow.normal (FlowSafe.normal A)
  cases action with
  | world =>
    simp only [execStmt]
    apply (reachFrame_toW r R cells A env.this safe.this).bind
    intro this _
    apply
      ((conversation code _ (.run code 0 (.prim .undef) this [] false) roots).withCells roots).bind
    intro _ _
    exact normal
  | closures fns =>
    exact
      (reachFrame_initClosures away objects objectRoot functionRoot code _ roots env safe decls fns
            (funs.length + 1)).bind
        fun _ _ => normal

end CoreJS

end

module

public import Operations.MachineInitializerWrapper
public import EsmSplit.CoreJS.AbruptRegion
public import EsmSplit.CoreJS.HostFrame

@[expose] public section

namespace EsmSplit.Approaches.Operations.InitializerStore

open CoreJS CoreJS.Machine CoreJS.InitializerCallBody MachineInitializerWrapper

variable {w : World} {s t : State w} {env caller : Env} {x : Name} {candidate : Expr}

private theorem namedScope (x : Name) : MachineScope.Scoped (.var x) := by
  intro w e e' agree k l ret
  exact OrderedGlobalRead.Immediate.eval (.named (agree.vars x (by simp [Expr.free]))) ret

private theorem sourceRead (s : State w) (env : Env) (x : Name) (n : Nat) :
    MachineScope.evaluate (n+12) env (.var x) s = readVar env x s := by
  change ((Next.over [] <$> guarded (do give (.val (← readVar env x)))) >>= Machine.run (n+11) >>= Ret.val?) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  cases readVar env x s <;> rfl

private theorem wrappedRead (s : State w) (env closed : Env) (x : Name) (n : Nat) :
    bodyRun (n+4) env closed (.var x) s = readVar env x s := by
  let k := [Frame.retStmt, Frame.stmtsRest closed []]
  change ((Next.over k <$> guarded (do give (.val (← readVar env x)))) >>= Machine.run (n+3) >>=
    Ret.flow? >>= Flow.functionResult) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  cases readVar env x s <;> rfl

abbrev outside (q : Nat) (node : HeapNode) := node.addr.region ≠ q

/-- At a reached wrapper around a live binding, the source runs on the
store without the helper, and the replacement runs on the installed store.
TDZ error allocation uses the active region and keeps its thrown identity.
The postcondition on a successful read also protects the returned object. -/
theorem named {q : Nat} (row : s = t.put q #[] #[]) (away : t.region ≠ q) (nonzero : 0 ≠ q)
    (h : ClosureAt t env (.var x) caller candidate) (captures : h.closed.Safe (outside q))
    (access : Access [] (outside q) t) (n : Nat) :
    let original := MachineScope.evaluate (n+12) env (.var x) s
    let wrapped := MachineScope.evaluate (n+12) caller candidate t
    original = wrapped.put q #[] #[] ∧ wrapped.Accessible [] (outside q) (SafeVal (outside q)) := by
  dsimp only
  rw [row, sourceRead, expression h (namedScope x) (n+4), wrappedRead]
  have lookup := h.captures.vars x (by simp [Expr.free])
  rw [readVar_agree lookup]
  have guard : Away q (fun _ => False) (outside q) := ⟨fun _ h => h, fun _ _ h => h⟩
  have errors : NativeErrorsFramed w (fun _ => True) q (fun _ => False) [] (outside q) :=
    nativeErrorsFramed (fun _ active => active.1) (fun _ => nonzero)
  have read := reachFrame_readVar guard errors h.closed x captures
  exact ⟨read.replace t #[] #[] access ⟨away, trivial⟩, read.accessible t access ⟨away, trivial⟩⟩

end EsmSplit.Approaches.Operations.InitializerStore

end

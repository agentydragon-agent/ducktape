module

public import Operations.MachineOuterOrdered

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineOuter

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {w : World} (dispatch : Nat → Call w)

/-- Even for a call initializer the entry step only pushes a frame. -/
theorem exec_small {n : Nat} (small : n < 2) (env : Env) (stmt : Stmt) :
    exec dispatch n env stmt = Machine.execStmt n env stmt := by
  funext s
  unfold exec inspectStmt
  split
  · rcases (show n = 0 ∨ n = 1 by omega) with rfl | rfl <;> rfl
  · rcases (show n = 0 ∨ n = 1 by omega) with rfl | rfl <;> rfl
  · rfl

theorem run_small {n : Nat} (small : n < 2) (units : List LinkedUnit) :
    run dispatch n units = Machine.runUnits n units := by
  induction units with
  | nil => rfl
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    rw [run, exec_small dispatch small, ih]
    rfl

theorem filter_inert (n : Nat) (us : List LinkedUnit) (s : State w) (root : s.region = 0) :
    run dispatch (n+2) us s = run dispatch (n+2) (us.filter fun u => !u.stmt.inert) s := by
  refine OrderedRows.filterInert (run dispatch (n+2)) (exec dispatch (n+2)) (fun _ _ => rfl) ?_ us s root
  intro u idle
  apply Stmt.inertCases (P := fun row => (exec dispatch (n+2) u.env row : M w Flow) =
    pure .normal) idle <;> intros <;> rfl


open CoreJS.Machine

private def evalOpen (n : Nat) (c : Config) : M w Flow :=
  fun s => (seek n c s).run dispatch

private theorem lookup {e e' : Env} {x : Name} (same : e.vars.lookup x = e'.vars.lookup x)
    (k l : List Frame) (n : Nat)
    (value : ∀ v, evalOpen dispatch n (.ret (.val v), k) = evalOpen dispatch n (.ret (.val v), l))
    (raised : ∀ v, evalOpen dispatch n (.raise v, k) = evalOpen dispatch n (.raise v, l)) :
    evalOpen dispatch (n+1) (.expr e (.var x), k) =
      evalOpen dispatch (n+1) (.expr e' (.var x), l) := by
  funext s
  simp only [evalOpen, seek, Config.stop?, Config.finished?, Config.pause?, boundary, Machine.step, Machine.enter,
    readVar_agree same, map_eq_pure_bind, guarded, attempt, M.bind_apply]
  cases readVar (W := w) e' x s with
  | ok v t => exact congrFun (value v) t
  | throw v t => exact congrFun (raised v) t
  | _ => rfl

private theorem invoke {a b : Use} (ret : OrderedGlobalRead.Returns w [a.frame] [b.frame])
    (callee : Val) (args : List Val) (n : Nat) :
    evalOpen dispatch n (.ret (.vals args), [.callArgs callee .undef, a.frame]) =
      evalOpen dispatch n (.ret (.vals args), [.callArgs callee .undef, b.frame]) := by
  cases n with
  | zero => rfl
  | succ n =>
    have h := OrderedGlobalRead.resumeRead (dispatch n callee .undef args)
      [a.frame] [b.frame] n (ret.value n) (ret.raised n)
    have done := M.bind_congr h (fun _ => rfl : ∀ r, (Ret.flow? r : M w Flow) = Ret.flow? r)
    match args with
    | [] | [_] | _ :: _ :: _ => cases a <;> cases b <;> exact done

private theorem arguments {e e' : Env} {args : List Expr} {a b : Use}
    (ret : OrderedGlobalRead.Returns w [a.frame] [b.frame])
    (inputs : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x)
    (callee : Val) (n : Nat) :
    evalOpen dispatch n (.args e args, [.callArgs callee .undef, a.frame]) =
      evalOpen dispatch n (.args e' args, [.callArgs callee .undef, b.frame]) := by
  rcases inputs with rfl | ⟨x, rfl, same⟩
  · cases n with
    | zero => rfl
    | succ n => exact invoke dispatch ret callee [] n
  · match n with
    | 0 | 1 => rfl
    | n+2 =>
      apply lookup dispatch same [.argHead e false [], .callArgs callee .undef, a.frame]
        [.argHead e' false [], .callArgs callee .undef, b.frame] n
      · intro v
        match n with
        | 0 | 1 | 2 => rfl
        | n+3 => exact invoke dispatch ret callee [v] n
      · intro v
        cases a <;> cases b <;> match n with
          | 0 | 1 | 2 | _+3 => rfl

private theorem named {e e' : Env} {args : List Expr} {a b : Use} {f : Name}
    (ret : OrderedGlobalRead.Returns w [a.frame] [b.frame])
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x)
    (n : Nat) :
    evalOpen dispatch n (.expr e (.var f), [.callCallee e args, a.frame]) =
      evalOpen dispatch n (.expr e' (.var f), [.callCallee e' args, b.frame]) := by
  cases n with
  | zero => rfl
  | succ n =>
    apply lookup dispatch callee
    · intro v
      cases n with
      | zero => rfl
      | succ n => exact arguments dispatch ret inputs v n
    · intro v
      cases a <;> cases b <;> match n with
        | 0 | 1 | _+2 => rfl

theorem declaration {e e' : Env} {f x : Name} {args : List Expr}
    (dest : e.vars.lookup x = e'.vars.lookup x)
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : args = [] ∨ ∃ y, args = [.var y] ∧ e.vars.lookup y = e'.vars.lookup y)
    (n : Nat) :
    exec dispatch (n+2) e (.decl .const x (.call (.var f) args)) =
      exec dispatch (n+2) e' (.decl .const x (.call (.var f) args)) := by
  exact named dispatch (a := .bindResult e x) (b := .bindResult e' x)
    ⟨OrderedGlobalRead.finish dest .const, fun m _ => by cases m <;> rfl⟩ callee inputs n

theorem expression {e e' : Env} {f : Name} {args : List Expr}
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : args = [] ∨ ∃ y, args = [.var y] ∧ e.vars.lookup y = e'.vars.lookup y)
    (n : Nat) :
    exec dispatch (n+2) e (.expr (.call (.var f) args)) =
      exec dispatch (n+2) e' (.expr (.call (.var f) args)) :=
  named dispatch (a := .discard) (b := .discard)
    ⟨fun _ _ => rfl, fun _ _ => rfl⟩ callee inputs n

end EsmSplit.Approaches.Operations.MachineOuter

end

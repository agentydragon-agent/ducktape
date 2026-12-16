module

public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.ScopeKernel

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedGlobalRead

open CoreJS CoreJS.Machine

variable {w : World}

/-- Resume a real read on two stacks. Even an abrupt answer carries the
post-read state into unwinding. A decline, violation or exhaustion stops both. -/
theorem resumeRead (m : M w Val) (k l : List Frame) (n : Nat)
    (value : ∀ v, (Machine.run true n (.ret (.val v), k) : M w Ret) =
      Machine.run true n (.ret (.val v), l))
    (raised : ∀ v, (Machine.run true n (.raise v, k) : M w Ret) =
      Machine.run true n (.raise v, l)) :
    ((Next.over k <$> guarded (do give (.val (← m)))) >>= Machine.run true n : M w Ret) =
      ((Next.over l <$> guarded (do give (.val (← m)))) >>= Machine.run true n) := by
  funext s
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  cases m s with
  | ok v next => exact congrFun (value v) next
  | throw v next => exact congrFun (raised v) next
  | _ => rfl

/-- A declaration frame consumes only the destination lookup. At zero
remaining ticks the machine stops before touching either destination. -/
theorem finish {env env' : Env} {x : Name} (same : env.vars.lookup x = env'.vars.lookup x)
    (kind : DeclKind) (n : Nat) (v : Val) :
    (Machine.run true n (.ret (.val v), [.declStmt env kind x]) : M w Ret) =
      Machine.run true n (.ret (.val v), [.declStmt env' kind x]) := by
  cases n with
  | zero => rfl
  | succ =>
    simp only [Machine.run, Config.stop?, Config.finished?, Config.pause?, step, resume,
      initVar_agree same, writeVar_agree same]

/-- Two stacks may save different environments. They must agree on both
ways an expression can return, with any amount of fuel left. -/
structure Returns (w : World) (k l : List Frame) : Prop where
  value : ∀ n v, (Machine.run true n (.ret (.val v), k) : M w Ret) =
    Machine.run true n (.ret (.val v), l)
  raised : ∀ n v, (Machine.run true n (.raise v, k) : M w Ret) =
    Machine.run true n (.raise v, l)

/-- Both forms produce a value in one entry step. GetBindingValue reads a
binding now. OrdinaryFunctionCreate (#sec-ordinaryfunctioncreate) saves
[[Environment]]; CoreJS keeps the free binding addresses, receiver and
home object. Equal current values would not suffice after a later write. -/
inductive Immediate (e e' : Env) : Expr → Prop where
  | named {x} : e.vars.lookup x = e'.vars.lookup x → Immediate e e' (.var x)
  | inlineFunc {f : Func} : Agree f.free e e' → Immediate e e' (.func f)

theorem Immediate.eval {e e' : Env} {a : Expr} {k l : List Frame}
    (same : Immediate e e' a) (ret : Returns w k l) (n : Nat) :
    (Machine.run true n (.expr e a, k) : M w Ret) =
      Machine.run true n (.expr e' a, l) := by
  cases n with
  | zero => rfl
  | succ n =>
    let run (m : M w Val) (stack : List Frame) : M w Ret :=
      Next.over stack <$> guarded (do give (.val (← m))) >>= Machine.run true n
    have resume (m : M w Val) : run m k = run m l :=
      resumeRead m k l n (ret.value n) (ret.raised n)
    cases same with
    | @named x h =>
      change run (readVar e x) k = run (readVar e' x) l
      rw [readVar_agree h, resume]
    | @inlineFunc f h =>
      change run (makeFunc e f) k = run (makeFunc e' f) l
      rw [makeFunc_agree h, resume]

/-- Initializers share the same destination frame, including unwinding
on abrupt completion. The value can come from a read, closure or call. -/
theorem initializeDecl {e e' : Env} {x : Name} {a : Expr}
    (dest : e.vars.lookup x = e'.vars.lookup x) (kind : DeclKind) (n : Nat)
    (same : Returns w [.declStmt e kind x] [.declStmt e' kind x] → ∀ m,
      (Machine.run true m (.expr e a, [.declStmt e kind x]) : M w Ret) =
        Machine.run true m (.expr e' a, [.declStmt e' kind x])) :
    (Machine.execStmt true (n+2) e (.decl kind x a) : M w Flow) =
      Machine.execStmt true (n+2) e' (.decl kind x a) := by
  unfold Machine.execStmt
  apply M.bind_congr _ (fun _ => rfl)
  exact same ⟨finish dest kind, fun m v => by cases m <;> rfl⟩ (n+1)

end EsmSplit.Approaches.Operations.OrderedGlobalRead

end

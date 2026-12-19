module

public import EsmSplit.CoreJS.Frame
public import EsmSplit.CoreJS.Machine

@[expose] public section

namespace CoreJS.Machine

/-- After the last ordinary operand has returned, the machine enters the
empty tail, returns its values, and prepends the saved operand. -/
theorem run_lastArg (env : Env) (v : Val) (k : List Frame) (n : Nat) :
    (run (n+3) (.ret (.val v), .argHead env false [] :: k) : M w Ret) =
      run n (.ret (.vals [v]), k) := by rfl

/-- The constructor sees exactly the remaining budget and the values at
the argument frame. A refusal or throw goes through the real guarded step. -/
theorem run_newArgs (ctor : Val) (k : List Frame) (n : Nat) (vs : List Val) :
    (run (n+1) (.ret (.vals vs), .newArgs ctor :: k) : M w Ret) =
      (Next.over k <$> guarded (do give (.val (← construct n ctor ctor vs))) >>= run n) := by
  match vs with
  | [] | [_] | _ :: _ :: _ => rfl

/-- All states returned by this configuration, including a paused return
or an unknown result, preserve the part of the state recorded by Extends. -/
def KeepsConfig (base : State w) (c : Config) : Prop :=
  ∀ n s, Extends base s → (run n c s).Keeps base

def KeepsOperand (base : State w) (env : Env) (a : Expr) : Prop :=
  ∀ k, (∀ v, KeepsConfig base (.ret (.val v), k)) →
    (∀ err, KeepsConfig base (.raise err, k)) → KeepsConfig base (.expr env a, k)

def KeepsArgs (base : State w) (env : Env) (args : List Expr) : Prop :=
  ∀ k, (∀ vs, KeepsConfig base (.ret (.vals vs), k)) →
    (∀ err, KeepsConfig base (.raise err, k)) → KeepsConfig base (.args env args, k)

theorem KeepsArgs.nil : KeepsArgs base env [] := by
  intro k values _ n s ext
  cases n with
  | zero => trivial
  | succ m => exact values [] m s ext

/-- An ordinary operand runs on the saved argHead. A normal return enters
the tail at the reached state; a raise bypasses it. Spread additionally
runs an iterator and therefore cannot use this rule. -/
theorem KeepsArgs.cons {a : Expr} (plain : a.argument.1 = false)
    (head : KeepsOperand base env a.argument.2) (tail : KeepsArgs base env args) :
    KeepsArgs base env (a :: args) := by
  intro k values raised n s ext
  cases n with
  | zero => trivial
  | succ n =>
    refine head (.argHead env a.argument.1 args :: k) ?_ ?_ n s ext
    · intro v m t ht
      cases m with
      | zero => trivial
      | succ m =>
        rw [plain]
        refine tail (.argTail [v] :: k) ?_ ?_ m t ht
        · intro vs j u hu
          cases j with
          | zero => trivial
          | succ j =>
            match vs with
            | [] | [_] | _ :: _ :: _ => exact values ([v] ++ _) j u hu
        · intro err j u hu
          cases j with
          | zero => trivial
          | succ j => exact raised err j u hu
    · intro err m t ht
      cases m with
      | zero => trivial
      | succ m => exact raised err m t ht

theorem KeepsOperand.string (v : JSString) : KeepsOperand base env (.str v) := by
  intro k values _ n s ext
  cases n with
  | zero => trivial
  | succ n => exact values (.str v) n s ext

end CoreJS.Machine

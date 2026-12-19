module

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

end CoreJS.Machine

module

public import Operations.LiveClosureSource

public section

namespace EsmSplit.Approaches.Operations.RecursiveSource

open CoreJS ModuleFiles LiveClosureSource

variable {W : World} {p : CallableReceiver.Plan} {tree : Readback}

/-- Enter the existing expression rule only for a single returned expression.
Three ticks pay for the statement list, return and root expression. -/
@[expose] def body (next : Call W) (fuel : Nat) (env : Env) : List CoreJS.Stmt → M W Flow
  | [.ret e] =>
    match fuel with
    | n + 3 => continueBody (Flow.ret <$> callSite next n env e) (execStmts (n + 2) env [])
    | _ => execStmts fuel env [.ret e]
  | ss => execStmts fuel env ss

private theorem body_stock (n : Nat) :
    body (W := W) (callFn (n - 3)) n = execStmts n := by
  funext env ss
  unfold body
  split
  · split
    · simp only [Nat.succ_sub_succ_eq_sub, Nat.sub_zero, callSite_stock, execStmts, execStmt]
    · rfl
  · rfl

/-- The reply in execStmt_tryCatch. Only an actual throw binds the catch
parameter. The handler and the remainder of the enclosing list stay stock. -/
@[expose] def reply (n : Nat) (env : Env) (param : Option CoreJS.Name)
    (handler : CoreJS.Stmt) : Except Val Flow → M W Flow
  | .ok flow => pure flow
  | .error value => do
    let caught ← match param with
      | some name => declare env [(name, { value := some value, mutable := true })]
      | none => pure env
    execStmt n caught handler

@[expose] def resume (n : Nat) (env : Env) (param : Option CoreJS.Name)
    (handler : CoreJS.Stmt) (rest : List CoreJS.Stmt) (run : M W Flow) :=
  continueBody (attempt run >>= reply n env param handler) (execStmts (n+1) env rest)

theorem fallback {n env param handler rest} {run : M W Flow} {s t u v}
    (thrown : run s = .throw v t) (caught : reply n env param handler (.error v) t = .ok .normal u) :
    resume n env param handler rest run s = execStmts (n+1) env rest u := by
  simp only [resume, continueBody, M.bind_apply, attempt, thrown, caught]

theorem stopped {n env param handler rest} {run : M W Flow} {s t why}
    (stop : run s = .unknown why t) :
    resume n env param handler rest run s = .unknown why t := by
  simp only [resume, continueBody, M.bind_apply, attempt, stop]

/-- Pay for the outer list, try and block before entering the return rule.
Both branches keep the original block scope and exact fuel. -/
@[expose] def guarded (next inner : Call W) (fuel : Nat) (env : Env) (ss : List CoreJS.Stmt) :
    M W Flow :=
  match ss with
  | .tryCatch (.block block) param handler :: rest =>
    match fuel with
    | n + 3 => resume (n+1) env param handler rest
        (enterBlock env block >>= fun localEnv => body inner n localEnv block)
    | _ => execStmts fuel env ss
  | _ => body next fuel env ss

private theorem guarded_stock (n : Nat) :
    guarded (W := W) (callFn (n - 3)) (callFn (n - 6)) n = execStmts n := by
  funext env ss
  unfold guarded
  split
  · split
    · rename_i k
      rw [show k + 3 - 6 = k - 3 by omega, body_stock, execStmts, execStmt_tryCatch]
      rfl
    · rfl
  · rw [body_stock]

/-- Keep ordinary dispatch in charge of proxy resolution, closure selection,
deferred calls and conversations. Only a normal local body gets the next call. -/
@[expose] def route (source : Option (View p tree)) (n : Nat) (next inner : Call W) : Call W :=
  fun callee this args =>
    match callee with
    | .obj a =>
      let regular := dispatchCall (fun x => x)
        (fun f => runLocalCall (if f.kind = .normal then guarded next inner n else execStmts n) f)
        (converse n) callee this args
      match source, this with
      | some view, .obj addr => if a = functionToString then LiveClosureSource.read view addr else regular
      | _, _ => regular
    | .host name =>
      -- Function.prototype.call takes its target from this, and the
      -- receiver from the first argument. Property lookup and all argument
      -- effects have already happened; toString ignores the remaining args.
      match source, this, args with
      | some view, .obj target, .obj addr :: _ =>
        if name = IntrinsicName.functionCall ∧ target = functionToString then
          LiveClosureSource.read view addr
        else callFn (n + 1) callee this args
      | _, _, _ => callFn (n + 1) callee this args
    | _ => callFn (n + 1) callee this args

@[expose] def call (source : Option (View p tree)) : Nat → Call W
  | 0 => callFn 0
  | n + 1 => route source n (call source (n - 3)) (call source (n - 6))
termination_by n => n

theorem call_stock (n : Nat) :
    call (W := W) (p := p) (tree := tree) none n = callFn n := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    cases n with
    | zero => rw [call]
    | succ n =>
      rw [call, ih (n - 3) (by omega), ih (n - 6) (by omega)]
      funext callee this args
      cases callee <;> simp only [route, guarded_stock, ite_self] <;> rfl

theorem run_stock (d : Display) (n : Nat) (program : Program) :
    run (call (p := p) (tree := tree) none) d n program = runProgram W d n program := by
  rw [show call (W := W) (p := p) (tree := tree) none = callFn from funext call_stock]
  exact LiveClosureSource.run_stock W d n program

theorem intrinsic (view : View p tree) (n : Nat) (addr : Addr) (args : List Val) :
    call (some view) (n + 1) (.obj functionToString) (.obj addr) args =
      dispatch view (n + 1) (.obj functionToString) (.obj addr) args := by
  rw [call]
  simp only [route, dispatch, ↓reduceIte]

/-- Forward to exactly the same authenticated read as a direct intrinsic
invocation. No source is obtained from the host or from the property key. -/
theorem forwarded (view : View p tree) (n : Nat) (addr : Addr) (rest : List Val) :
    call (W := W) (some view) (n + 1) (.host IntrinsicName.functionCall)
        (.obj functionToString) (.obj addr :: rest) =
      call (some view) (n + 1) (.obj functionToString) (.obj addr) rest := by
  rw [call]
  simp only [route, and_self, ↓reduceIte]

theorem site_frame {G r R cells A n env} {next : Call W}
    (framed : CallFramed G r R cells A next)
    (eval : ∀ e, ReachFrame G r R cells A (SafeVal A) (evalExpr n env e : M W Val))
    (args : ∀ es, ReachFrame G r R cells A (fun vs => ∀ v ∈ vs, SafeVal A v) (evalArgs n env es : M W _))
    (get : ∀ base key, SafeVal A base →
      ReachFrame G r R cells A (SafeVal A) (getProp (callFn n) base key : M W Val))
    (stock : ∀ e, ReachFrame G r R cells A (SafeVal A) (evalExpr (n+1) env e : M W Val))
    (e : Expr) : ReachFrame G r R cells A (SafeVal A) (callSite next n env e) := by
  cases e <;> simp only [callSite] <;> try exact stock _
  case call f es =>
    exact (eval f).bind fun v hv =>
      (args es).bind fun vs hs => framed v .undef vs hv (fun _ hn => by cases hn) hs
  case callMethod o k es =>
    exact (eval o).bind fun base hb => (eval k).bind fun key _ =>
      (get base key hb).bind fun f hf => (args es).bind fun vs hvs => framed f base vs hf hb hvs

private theorem site_le {n m : Nat} (le : n ≤ m) {a b : Call W}
    (calls : Call.le a b) (env : Env) (e : Expr) :
    callSite a n env e ⊑ callSite b m env e := by
  have h := mono (W := W) n m le
  cases e <;> simp only [callSite] <;> try exact (mono _ _ (Nat.succ_le_succ le)).expr env _
  case call f es =>
    exact M.le_bind (h.expr env f) fun _ => M.le_bind (h.args env es) fun _ => calls _ _ _
  case callMethod o k es =>
    exact M.le_bind (h.expr env o) fun _ => M.le_bind (h.expr env k) fun _ =>
      M.le_bind (getProp_le h.callLe _ _) fun _ => M.le_bind (h.args env es) fun _ => calls _ _ _

private theorem body_le {n m : Nat} (le : n ≤ m) {a b : Call W}
    (calls : Call.le a b) (env : Env) (ss : List CoreJS.Stmt) :
    body a n env ss ⊑ body b m env ss := by
  have stock := (mono (W := W) n m le).stmts env ss
  cases ss with
  | nil => exact stock
  | cons s rest =>
    cases rest with
    | cons => cases s <;> exact stock
    | nil =>
      cases s <;> try exact stock
      case ret e =>
        match n, m with
        | 0, _ | 1, _ | 2, _ => exact M.le_outOfFuel _
        | n + 3, m + 3 =>
          simp only [body, continueBody, execStmts]
          exact M.le_bind (M.le_map _ (site_le (by omega) calls env e)) fun _ => M.le_refl _
        | _ + 3, 0 | _ + 3, 1 | _ + 3, 2 => omega

private theorem guarded_le {n m : Nat} (le : n ≤ m) {a b c d : Call W}
    (calls : Call.le a b) (inner : Call.le c d) (env : Env) (ss : List CoreJS.Stmt) :
    guarded a c n env ss ⊑ guarded b d m env ss := by
  unfold guarded
  split
  · rename_i block param handler rest
    match n, m with
    | 0, _ | 1, _ | 2, _ => exact M.le_outOfFuel _
    | n + 3, m + 3 =>
      simp only [resume, continueBody]
      apply M.le_bind
      · apply M.le_bind
        · exact attempt_le (M.le_bind (M.le_refl _) fun _ => body_le (by omega) inner _ _)
        · intro result
          cases result with
          | ok => exact M.le_refl _
          | error =>
            simp only [reply]
            cases param <;> exact M.le_bind (M.le_refl _) fun e => (mono (n+1) (m+1) (by omega)).stmt e handler
      · intro flow
        cases flow <;> first | exact M.le_refl _ | exact (mono _ _ (by omega)).stmts _ _
    | _ + 3, 0 | _ + 3, 1 | _ + 3, 2 => omega
  · exact body_le le calls _ _

private theorem route_le (source : Option (View p tree)) {n m : Nat} (le : n ≤ m)
    {a b c d : Call W} (calls : Call.le a b) (inner : Call.le c d) :
    Call.le (route source n a c) (route source m b d) := by
  intro callee this args
  have h := mono (W := W) n m le
  have regular :
      (dispatchCall (fun x => x)
        (fun f => runLocalCall (if f.kind = .normal then guarded a c n else execStmts n) f)
        (converse n) callee this args : M W Val) ⊑
      dispatchCall (fun x => x)
        (fun f => runLocalCall (if f.kind = .normal then guarded b d m else execStmts m) f)
        (converse m) callee this args := by
    unfold dispatchCall dispatchCallWithDeferred runLocalCall hostInvoke
    repeat' first
      | exact guarded_le le calls inner _ _
      | mono_part h
      | apply AsyncPrefix.invokeBody_le
      | mono_step
    dsimp only
    split
    · apply AsyncPrefix.invokeBody_le
      unfold ordinaryCallBody
      split <;> repeat' first | exact guarded_le le calls inner _ _ | mono_part h | mono_step
    · unfold ordinaryCallBody
      split <;> repeat' first | exact guarded_le le calls inner _ _ | mono_part h | mono_step
  have stock := (mono (W := W) _ _ (Nat.succ_le_succ le)).call callee this args
  cases callee <;> try exact stock
  case host name =>
    simp only [route]
    split
    · split <;> first | exact M.le_refl _ | exact stock
    · exact stock
  cases source <;> cases this <;> try exact regular
  simp only [route]
  split <;> first | exact M.le_refl _ | exact regular

theorem call_le (source : Option (View p tree)) (n m : Nat) (le : n ≤ m) :
    Call.le (call (W := W) source n) (call source m) := by
  induction n using Nat.strongRecOn generalizing m with
  | ind n ih =>
    cases n with
    | zero => rw [call]; exact fun _ _ _ => M.le_outOfFuel _
    | succ n =>
      cases m with
      | zero => omega
      | succ m =>
        rw [call, call]
        exact route_le source (by omega) (ih (n - 3) (by omega) (m - 3) (by omega))
          (ih (n - 6) (by omega) (m - 6) (by omega))

/-- Increasing fuel preserves the RHS and its completion. The subsequent
write uses the resulting state and does not consume expression fuel. -/
theorem var_le (source : Option (View p tree)) {n m : Nat} (le : n ≤ m)
    (env : Env) (x : CoreJS.Name) (e : Expr) :
    step (call (W := W) source) n env (.decl .var x e) ⊑
      step (call source) m env (.decl .var x e) := by
  match n, m with
  | 0, _ | 1, _ => exact M.le_outOfFuel _
  | n + 2, m + 2 =>
    simp only [step, varRhs]
    have h : n ≤ m := by omega
    exact M.le_bind (site_le h (call_le source n m h) env e) fun _ => M.le_refl _
  | _ + 2, 0 | _ + 2, 1 => omega

end EsmSplit.Approaches.Operations.RecursiveSource

end

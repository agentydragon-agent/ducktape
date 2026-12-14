module

public import Operations.LiveClosureSource

public section

namespace EsmSplit.Approaches.Operations.RecursiveSource

open CoreJS ModuleFiles LiveClosureSource

variable {W : World} {p : CallableReceiver.Plan} {tree : Readback}

/-- Follow evalArgs's left-to-right binds, including the decreasing fuel of
the tail. Lift a root call or final binary conversion; iteration remains stock. -/
@[expose] def arguments (next : Nat → Call W) : Nat → Env → List Expr → M W (List Val)
  | 0, _, _ => outOfFuel
  | _ + 1, _, [] => pure []
  | n + 1, env, e :: es => do
    let (spread, operand) := e.argument
    let value ← rhs next n env operand
    let values ← if spread then iteratorValues n (callFn n) value else pure [value]
    return values ++ (← arguments next n env es)

@[expose] def returned (next : Nat → Call W) (n : Nat) (env : Env) : Expr → M W Val
  | .call f es => directExprCall (next n) (evalExpr n env f) (arguments next n env es)
  | e => callSite (next n) n env e

theorem arguments_stock (n : Nat) (env : Env) (es : List Expr) :
    arguments (W := W) callFn n env es = evalArgs n env es := by
  have stock : rhs (W := W) callFn = evalExpr := by
    funext k env e
    cases k <;> cases e <;> rfl
  induction n generalizing es with
  | zero => rfl
  | succ n ih =>
    cases es <;> simp only [arguments, evalArgs, stock, ih]

private theorem returned_stock (n : Nat) (env : Env) (e : Expr) :
    returned (W := W) callFn n env e = evalExpr (n+1) env e := by
  cases e <;> simp only [returned, arguments_stock, callSite_stock] <;> rfl

/-- The statement list already paid one tick. A return pays for the
statement and the root expression; all other statements stay stock. -/
@[expose] def statement (next : Nat → Call W) (fuel : Nat) (env : Env) : CoreJS.Stmt → M W Flow
  | .ret e =>
    match fuel with
    | n + 2 => Flow.ret <$> returned next n env e
    | _ => execStmt fuel env (.ret e)
  | st => execStmt fuel env st

/-- As in execStmts, only normal fallthrough reaches the tail. Both
computations get the predecessor bound and use the same local scope. -/
@[expose] def body (next : Nat → Call W) : Nat → Env → List CoreJS.Stmt → M W Flow
  | 0, _, _ => outOfFuel
  | _ + 1, _, [] => pure .normal
  | n + 1, env, st :: rest => continueBody (statement next n env st) (body next n env rest)

private theorem statement_stock (n : Nat) (env : Env) (st : CoreJS.Stmt) :
    statement (W := W) callFn n env st = execStmt n env st := by
  unfold statement
  split
  · split
    · simp only [returned_stock, execStmt]
    · rfl
  · rfl

theorem body_stock (n : Nat) :
    body (W := W) callFn n = execStmts n := by
  induction n with
  | zero => rfl
  | succ n ih =>
    funext env ss
    cases ss <;> simp only [body, execStmts, statement_stock, ih]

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
@[expose] def guarded (next : Nat → Call W) (fuel : Nat) (env : Env) (ss : List CoreJS.Stmt) :
    M W Flow :=
  match ss with
  | .tryCatch (.block block) param handler :: rest =>
    match fuel with
    | n + 3 => resume (n+1) env param handler rest
        (enterBlock env block >>= fun localEnv => body next n localEnv block)
    | _ => execStmts fuel env ss
  | _ => body next fuel env ss

private theorem guarded_stock (n : Nat) :
    guarded (W := W) callFn n = execStmts n := by
  funext env ss
  unfold guarded
  split
  · split
    · rename_i k
      rw [body_stock, execStmts, execStmt_tryCatch]
      rfl
    · rfl
  · rw [body_stock]

/-- Keep ordinary dispatch in charge of proxy resolution, closure selection,
deferred calls and conversations. Only a normal local body gets the next call. -/
@[expose] def route (source : Option (View p tree)) (n : Nat) (next : Nat → Call W) : Call W :=
  fun callee this args =>
    match callee with
    | .obj a =>
      let regular := dispatchCall (fun x => x)
        (fun f => runLocalCall (if f.kind = .normal then guarded next n else execStmts n) f)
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
  | n + 1 => route source n (fun i => if _h : i ≤ n then call source i else callFn i)
termination_by n => n

theorem call_stock (n : Nat) :
    call (W := W) (p := p) (tree := tree) none n = callFn n := by
  induction n using Nat.strongRecOn with
  | ind n ih =>
    cases n with
    | zero => rw [call]
    | succ n =>
      rw [call]
      have stock : (fun i => if _ : i ≤ n then call (W := W) (p := p) (tree := tree) none i else callFn i) = callFn := by
        funext i
        split
        · exact ih i (by omega)
        · rfl
      rw [stock]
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

/-- Only smaller calls may be used by the given pair of evaluators. -/
def CallsThrough (a b : Nat → Call W) (n m : Nat) : Prop :=
  ∀ i j, i ≤ n → j ≤ m → i ≤ j → Call.le (a i) (b j)

theorem rhs_le {n m : Nat} (le : n ≤ m) {a b : Nat → Call W}
    (calls : CallsThrough a b n m) (env : Env) (e : Expr) :
    rhs a n env e ⊑ rhs b m env e := by
  match n, m with
  | 0, _ => exact M.le_outOfFuel _
  | _+1, 0 => omega
  | i+1, j+1 =>
    have h : i ≤ j := by omega
    have stock := mono (W := W) i j h
    have conversion := calls i j (by omega) (by omega) h
    have site := site_le h conversion env
    cases e <;> simp only [rhs] <;> try exact site _
    case binary op x y =>
      apply M.le_bind (stock.expr env x)
      intro vx
      apply M.le_bind (stock.expr env y)
      intro vy
      exact applyBinary_le conversion op vx vy

theorem arguments_le {n m : Nat} (le : n ≤ m) {a b : Nat → Call W}
    (calls : CallsThrough a b n m) (env : Env) (es : List Expr) :
    arguments a n env es ⊑ arguments b m env es := by
  induction n generalizing m es with
  | zero => exact M.le_outOfFuel _
  | succ n ih =>
    cases m with
    | zero => omega
    | succ m =>
      have h : n ≤ m := by omega
      cases es with
      | nil => exact M.le_refl _
      | cons e es =>
        unfold arguments
        generalize e.argument = arg
        obtain ⟨spread, operand⟩ := arg
        have smaller : CallsThrough a b n m := fun i j hi hj => calls i j (by omega) (by omega)
        apply M.le_bind (rhs_le h smaller env operand)
        intro v
        have tail := ih h smaller es
        cases spread
        · exact M.le_bind (M.le_refl _) fun _ => M.le_bind tail fun _ => M.le_refl _
        · exact M.le_bind (iteratorValues_le (mono n m h).callLe h v) fun _ =>
            M.le_bind tail fun _ => M.le_refl _

private theorem returned_le {n m : Nat} (le : n ≤ m) {a b : Nat → Call W}
    (calls : CallsThrough a b n m) (env : Env) (e : Expr) :
    returned a n env e ⊑ returned b m env e := by
  have finalCall := calls n m (Nat.le_refl _) (Nat.le_refl _) le
  cases e <;> simp only [returned] <;> try exact site_le le finalCall _ _
  case call f es =>
    exact M.le_bind ((mono n m le).expr env f) fun _ =>
      M.le_bind (arguments_le le calls env es) fun _ => finalCall _ _ _

private theorem statement_le {n m : Nat} (le : n ≤ m) {a b : Nat → Call W}
    (calls : CallsThrough a b n m) (env : Env) (st : CoreJS.Stmt) :
    statement a n env st ⊑ statement b m env st := by
  unfold statement
  split
  · rename_i e
    match n, m with
    | 0, _ | 1, _ => exact M.le_outOfFuel _
    | n + 2, m + 2 =>
      exact M.le_map Flow.ret
        (returned_le (by omega) (fun i j hi hj => calls i j (by omega) (by omega)) env e)
    | _ + 2, 0 | _ + 2, 1 => omega
  · exact (mono n m le).stmt env st

theorem body_le {n m : Nat} (le : n ≤ m) {a b : Nat → Call W}
    (calls : CallsThrough a b n m) (env : Env) (ss : List CoreJS.Stmt) :
    body a n env ss ⊑ body b m env ss := by
  induction n generalizing m ss with
  | zero => exact M.le_outOfFuel _
  | succ n ih =>
    cases m with
    | zero => omega
    | succ m =>
      cases ss with
      | nil => exact M.le_refl _
      | cons st rest =>
        have h : n ≤ m := by omega
        have smaller : CallsThrough a b n m := fun i j hi hj => calls i j (by omega) (by omega)
        simp only [body, continueBody]
        apply M.le_bind (statement_le h smaller env st)
        intro flow
        cases flow <;> first | exact ih h smaller rest | exact M.le_refl _

private theorem guarded_le {n m : Nat} (le : n ≤ m) {a b : Nat → Call W}
    (calls : CallsThrough a b n m) (env : Env) (ss : List CoreJS.Stmt) :
    guarded a n env ss ⊑ guarded b m env ss := by
  unfold guarded
  split
  · rename_i block param handler rest
    match n, m with
    | 0, _ | 1, _ | 2, _ => exact M.le_outOfFuel _
    | n + 3, m + 3 =>
      simp only [resume, continueBody]
      apply M.le_bind
      · apply M.le_bind
        · exact attempt_le (M.le_bind (M.le_refl _) fun _ => body_le (by omega) (fun i j hi hj => calls i j (by omega) (by omega)) _ _)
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
    {a b : Nat → Call W} (calls : CallsThrough a b n m) :
    Call.le (route source n a) (route source m b) := by
  intro callee this args
  have h := mono (W := W) n m le
  have regular :
      (dispatchCall (fun x => x)
        (fun f => runLocalCall (if f.kind = .normal then guarded a n else execStmts n) f)
        (converse n) callee this args : M W Val) ⊑
      dispatchCall (fun x => x)
        (fun f => runLocalCall (if f.kind = .normal then guarded b m else execStmts m) f)
        (converse m) callee this args := by
    unfold dispatchCall dispatchCallWithDeferred runLocalCall hostInvoke
    repeat' first
      | exact guarded_le le calls _ _
      | mono_part h
      | apply AsyncPrefix.invokeBody_le
      | mono_step
    dsimp only
    split
    · apply AsyncPrefix.invokeBody_le
      unfold ordinaryCallBody
      split <;> repeat' first | exact guarded_le le calls _ _ | mono_part h | mono_step
    · unfold ordinaryCallBody
      split <;> repeat' first | exact guarded_le le calls _ _ | mono_part h | mono_step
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
        apply route_le source (by omega)
        intro i j hi hj hij
        simp only [hi, hj, ↓reduceDIte]
        exact ih i (by omega) j hij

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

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

-- Observe the fuel left by the callee without invoking any code. The
-- first frame discards its value and each break scope costs one tick.
private theorem normal_probe (s : State w) (n count : Nat) :
    Machine.run n (.ret (.flow .normal), List.replicate count .breakScope) s =
      if count < n then .ok (.flow .normal) s else .fuel := by
  induction count generalizing n with
  | zero => cases n <;> rfl
  | succ count ih =>
    rw [List.replicate_succ]
    cases n with
    | zero => rfl
    | succ n =>
      simp only [Nat.succ_lt_succ_iff]
      exact ih n

private theorem callee_budget {m n : Nat} {x y : Val} {s t : State w}
    (same : ∀ k, Machine.run (m+1) (.ret (.val x), k) s =
      Machine.run (n+1) (.ret (.val y), k) t) : m = n := by
  have probe (i : Nat) : Machine.run m (.ret (.flow .normal), List.replicate i .breakScope) s =
      Machine.run n (.ret (.flow .normal), List.replicate i .breakScope) t :=
    same (.exprStmt :: List.replicate i .breakScope)
  rcases Nat.lt_trichotomy m n with h | h | h
  · have bad := probe m
    simp [normal_probe, h] at bad
  · exact h
  · have bad := probe n
    simp [normal_probe, h] at bad

-- With two frames already below the operand, a nested call cannot
-- match the outer boundary until the operand has returned.
private theorem no_boundary {c : Config} (hc : c.finished? = (none : Option (M w Ret)))
    (first last : Frame) : boundary (c.under [first, last]) = none := by
  cases h : boundary (c.under [first, last]) with
  | none => rfl
  | some hit =>
    obtain ⟨site, eq⟩ := hit
    have len := congrArg (fun d : Config => d.2.length) eq
    simp [Config.under, CallSite.config] at len
    have ctrl := congrArg Prod.fst eq
    obtain ⟨ctrl', stack⟩ := c
    change stack = [] at len
    change ctrl' = .ret (.vals site.args) at ctrl
    subst stack ctrl'
    contradiction

private theorem callee_cut_aux (e : Env) (args : List Expr) (a : Use)
    (c : Config) (n : Nat) (s : State w) :
    (∃ x m t, seek n (c.under [.callCallee e args, a.frame]) s = seek (m+1) (.ret (.val x), [.callCallee e args, a.frame]) t ∧
      ∀ i, Machine.run n (c.under i) s = Machine.run (m+1) (.ret (.val x), i) t) ∨
    (∃ r, seek n (c.under [.callCallee e args, a.frame]) s = .over r ∧ ∀ x t, Machine.run n c s ≠ .ok (.val x) t) := by
  induction n generalizing c s with
  | zero => exact .inr ⟨_, rfl, fun _ _ h => by cases h⟩
  | succ n ih =>
    cases hc : c.finished? (W := w) with
    | some r =>
      rcases Config.finished_cases hc with ⟨v, rfl⟩ | ⟨r, rfl⟩
      · right
        cases a <;> match n with
          | 0 | 1 | _+2 => exact ⟨_, rfl, fun _ _ h => by cases h⟩
      · cases r with
        | val v => exact .inl ⟨v, n, s, rfl, fun _ => rfl⟩
        | vals vs =>
          match vs with
          | [] | [_] | _ :: _ :: _ => exact .inr ⟨_, rfl, fun _ _ h => by cases h⟩
        | _ => exact .inr ⟨_, rfl, fun _ _ h => by cases h⟩
    | none =>
      cases hp : c.pause? (W := w) with
      | some p =>
        obtain ⟨read, fs⟩ := p
        right
        rw [seek]
        simp only [Config.stop?, Config.finished?_under hc, MachineScope.pause_under hc, hp, Option.map]
        refine ⟨_, rfl, ?_⟩
        intro x t
        rw [Machine.run]
        simp only [Config.stop?, hc, hp, map_eq_pure_bind, M.bind_apply]
        cases read s <;> intro bad <;> cases bad
      | none =>
        have advance (i : List Frame) : Machine.run (n+1) (c.under i) s =
            (step (hooks w n) c >>= fun d => Machine.run n (d.under i)) s := by
          rw [Machine.run]
          unfold Config.stop?
          rw [Config.finished?_under hc, MachineScope.pause_under hc, hp]
          change (step (hooks w n) (c.under i) >>= Machine.run n) s = _
          rw [step_under _ _ _ hc, map_eq_pure_bind, bind_assoc]
          simp only [pure_bind]
        have away : boundary (c.under [.callCallee e args, a.frame]) = none := by
          exact no_boundary hc _ _
        rw [seek]
        simp only [Config.stop?, Config.finished?_under hc, MachineScope.pause_under hc, hp,
          Option.map, away, step_under _ _ _ hc, map_eq_pure_bind, M.bind_apply]
        have bare := advance []
        simp only [Config.under, List.append_nil, Prod.mk.eta] at bare
        cases h : step (hooks w n) c s with
        | ok d t =>
          rcases ih d t with ⟨v, m, u, hit, same⟩ | ⟨r, done, miss⟩
          · left
            refine ⟨v, m, u, hit, fun i => ?_⟩
            rw [advance]
            simp only [M.bind_apply, h]
            exact same i
          · right
            refine ⟨r, done, fun v u => ?_⟩
            rw [bare]
            simp only [M.bind_apply, h]
            exact miss v u
        | _ =>
          right
          refine ⟨_, rfl, fun v u => ?_⟩
          rw [bare]
          simp only [M.bind_apply, h]
          intro bad
          cases bad

private theorem callee {e e' : Env} {args : List Expr} {a b : Use} {f : Expr}
    (fn : MachineScope.SameExpr w e e' f)
    (ordinary : ∀ n, (Machine.run n (.expr e f, [.callCallee e args, a.frame]) : M w Ret) =
      Machine.run n (.expr e' f, [.callCallee e' args, b.frame]))
    (next : ∀ v m, evalOpen dispatch m (.args e args, [.callArgs v .undef, a.frame]) =
      evalOpen dispatch m (.args e' args, [.callArgs v .undef, b.frame])) (n : Nat) :
    evalOpen dispatch n (.expr e f, [.callCallee e args, a.frame]) =
      evalOpen dispatch n (.expr e' f, [.callCallee e' args, b.frame]) := by
  funext s
  have same (i : List Frame) := congrFun (fn (k := i) (l := i) ⟨fun _ _ => rfl, fun _ _ => rfl⟩ n) s
  unfold evalOpen
  have cut (env : Env) (u : Use) := callee_cut_aux env args u (.expr env f, []) n s
  simp only [Config.under, List.nil_append] at cut
  rcases cut e a with ⟨x, m, t, hit, run⟩ | ⟨r, done, miss⟩
  · rcases cut e' b with ⟨y, p, u, hit', run'⟩ | ⟨r, done, miss⟩
    · have agree i := (run i).symm.trans ((same i).trans (run' i))
      have budget := callee_budget agree
      have vals : Res.ok (.val x : Ret) t = .ok (.val y) u := agree []
      cases vals
      subst p
      rw [hit, hit']
      exact congrFun (next x m) t
    · exact False.elim (miss x t ((same []).symm.trans (run [])))
  · rcases cut e' b with ⟨y, p, u, hit', run'⟩ | ⟨r', done', _⟩
    · exact False.elim (miss y u ((same []).trans (run' [])))
    · have stock := seek_machine n (.expr e f, [.callCallee e args, a.frame]) s
      rw [ordinary, ← seek_machine, done, done'] at stock
      rw [done, done']
      exact stock

private theorem checkedCallee {e e' : Env} {f : Expr} {args : List Expr} {a b : Use}
    (ret : OrderedGlobalRead.Returns w [a.frame] [b.frame])
    (fn : MachineScope.SameExpr w e e' f)
    (inputs : args = [] ∨ ∃ x, args = [.var x] ∧ e.vars.lookup x = e'.vars.lookup x)
    (n : Nat) :
    evalOpen dispatch n (.expr e f, [.callCallee e args, a.frame]) =
      evalOpen dispatch n (.expr e' f, [.callCallee e' args, b.frame]) := by
  refine callee dispatch fn ?_ (arguments dispatch ret inputs) n
  have argv : MachineScope.SameArgs w e e' args := by
    rcases inputs with rfl | ⟨x, rfl, same⟩
    · exact MachineScope.SameArgs.nil
    · refine MachineScope.SameArgs.cons (a := .var x) ?_ MachineScope.SameArgs.nil
      intro k l cont m
      exact OrderedGlobalRead.Immediate.eval (.named same) cont m
  intro m
  exact MachineScope.SameExpr.call fn argv ret (m+1)

theorem declaration {e e' : Env} {f x : Name} {args : List Expr}
    (dest : e.vars.lookup x = e'.vars.lookup x)
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : args = [] ∨ ∃ y, args = [.var y] ∧ e.vars.lookup y = e'.vars.lookup y)
    (n : Nat) :
    exec dispatch (n+2) e (.decl .const x (.call (.var f) args)) =
      exec dispatch (n+2) e' (.decl .const x (.call (.var f) args)) := by
  exact checkedCallee dispatch (a := .bindResult e x) (b := .bindResult e' x)
    ⟨OrderedGlobalRead.finish dest .const, fun m _ => by cases m <;> rfl⟩
    (fun {_ _} cont m => OrderedGlobalRead.Immediate.eval (.named callee) cont m) inputs n

theorem expression {e e' : Env} {f : Name} {args : List Expr}
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : args = [] ∨ ∃ y, args = [.var y] ∧ e.vars.lookup y = e'.vars.lookup y)
    (n : Nat) :
    exec dispatch (n+2) e (.expr (.call (.var f) args)) =
      exec dispatch (n+2) e' (.expr (.call (.var f) args)) :=
  checkedCallee dispatch (a := .discard) (b := .discard)
    ⟨fun _ _ => rfl, fun _ _ => rfl⟩
    (fun {_ _} cont m => OrderedGlobalRead.Immediate.eval (.named callee) cont m) inputs n


/-- Identical scopes need no restriction. When the scope changes,
ordinary statements use the machine check; open calls need a proof
that also tracks the budget at which the handler is invoked. -/
def supported : Stmt → Bool
  | .decl .const _ (.call f args) | .expr (.call f args) =>
    (MachineScope.check f).isSome && OrderedCall.simple args
  | stmt => OrderedMachine.supported stmt

def compatible : List LinkedUnit → List LinkedUnit → Bool
  | [], [] => true
  | u :: us, v :: vs => (decide (u.env = v.env) || supported u.stmt) && compatible us vs
  | _, _ => false


private theorem statement {e e' : Env} {stmt : Stmt}
    (agree : Agree stmt.free e e') (ok : supported stmt = true) (n : Nat) :
    exec dispatch (n+2) e stmt = exec dispatch (n+2) e' stmt := by
  unfold supported at ok
  split at ok
  · rename_i x f args
    obtain ⟨ok, inputs⟩ := Bool.and_eq_true_iff.mp ok
    obtain ⟨⟨scope⟩, _⟩ := Option.isSome_iff_exists.mp ok
    exact checkedCallee dispatch (a := .bindResult e x) (b := .bindResult e' x)
      ⟨OrderedGlobalRead.finish (agree.vars _ (by simp [Stmt.free])) .const, fun m _ => by cases m <;> rfl⟩
      (scope (agree.mono fun y hy => by simp [Stmt.free, Expr.free, hy]))
      (OrderedCall.inputs inputs fun y hy => agree.vars y (by simp [Stmt.free, Expr.free, hy])) n
  · rename_i f args
    obtain ⟨ok, inputs⟩ := Bool.and_eq_true_iff.mp ok
    obtain ⟨⟨scope⟩, _⟩ := Option.isSome_iff_exists.mp ok
    exact checkedCallee dispatch (a := .discard) (b := .discard) ⟨fun _ _ => rfl, fun _ _ => rfl⟩
      (scope (agree.mono fun y hy => by simp [Stmt.free, Expr.free, hy]))
      (OrderedCall.inputs inputs fun y hy => agree.vars y (by simp [Stmt.free, Expr.free, hy])) n
  · rename_i noDecl noExpr
    have ordinary (env : Env) : exec dispatch (n+2) env stmt = Machine.execStmt (n+2) env stmt := by
      funext s
      unfold exec inspectStmt
      split
      · exact False.elim (noDecl _ _ _ rfl)
      · exact False.elim (noExpr _ _ rfl)
      · rfl
    rw [ordinary, ordinary]
    rcases Bool.or_eq_true_iff.mp ok with call | other
    · exact OrderedCall.same agree call n
    · exact MachineScope.statement agree other n

theorem run_same {us vs : List LinkedUnit} (same : SameUnits us vs)
    (ok : compatible us vs = true) (n : Nat) :
    run dispatch (n+2) us = run dispatch (n+2) vs := by
  induction same with
  | nil => rfl
  | @cons u v us vs hu _ ih =>
    obtain ⟨id, stmt, env⟩ := u
    obtain ⟨id', stmt', env'⟩ := v
    obtain ⟨ids, stmts, agree⟩ := hu
    dsimp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at ids stmts agree
    subst id'
    subst stmt'
    simp only [compatible, Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq,
      LinkedUnit.env, LinkedUnit.stmt] at ok
    rw [run, run, ih ok.2]
    rcases ok.1 with rfl | shape
    · rfl
    · rw [statement dispatch agree shape n]

open OrderedMachine (active sameStart)

variable {p q : Program} {d : Display}

theorem full (l : CheckedLink p w d) (fuel : Nat) (root : l.ready.region = 0)
    (ok : compatible (executableUnits l) (active l) = true) :
    schedule dispatch fuel l = run dispatch fuel (unitsOf l.linked) l.ready := by
  unfold schedule
  split
  · rename_i small
    rw [run_small dispatch small]
  · obtain ⟨n, rfl⟩ : ∃ n, fuel = n+2 := ⟨fuel-2, by omega⟩
    rw [filter_inert dispatch n (unitsOf l.linked) l.ready root]
    exact congrFun (run_same dispatch (captured (active l)) ok n) l.ready

/-- Compare the original linked schedules directly. Only changed scopes
need a check; equal ones may contain arbitrary nested machine code. -/
theorem ordered_full (links : OrderedLinks p q) (l : CheckedLink p w d) (r : CheckedLink q w d)
    (ok : compatible (active l) (active r) = true) (fuel : Nat)
    (start : fuel = 1 → sameStart (unitsOf l.linked) (unitsOf r.linked) = true) :
    run dispatch fuel (unitsOf l.linked) l.ready = run dispatch fuel (unitsOf r.linked) r.ready := by
  by_cases small : fuel < 2
  · have h := ordered links l r dispatch fuel start
    rw [run_small dispatch small, run_small dispatch small]
    simpa only [schedule, ite_eq_left small] using h
  obtain ⟨n, rfl⟩ : ∃ n, fuel = n+2 := ⟨fuel-2, by omega⟩
  obtain ⟨pair, ready, root, _, same, _⟩ := links
  rw [OrderedMachine.unique l (pair.before.forWorld w d),
    OrderedMachine.unique r (pair.after.forWorld w d)] at ok ⊢
  simp only [CheckedLink.forWorld, ← ready]
  rw [filter_inert dispatch n _ _ root, filter_inert dispatch n (unitsOf pair.after.linked) _ root,
    run_same dispatch same ok n]

end EsmSplit.Approaches.Operations.MachineOuter

end

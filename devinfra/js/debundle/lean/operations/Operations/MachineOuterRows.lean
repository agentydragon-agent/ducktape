module

public import Operations.MachineOuterOrdered
public import Operations.MachineScopeCheck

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

private theorem args_tail_step (vs : List Val) (stack : List Frame) (n : Nat) :
    Machine.run (W := w) (n+1) (.ret (.vals vs), .argTail [] :: stack) =
      Machine.run (W := w) n (.ret (.vals vs), stack) := by
  have stepState (s : State w) :
      step (Machine.hooks w n) (.ret (.vals vs), .argTail [] :: stack) s =
        .ok (.ret (.vals vs), stack) s := by
    rfl
  funext s
  rw [Machine.run]
  simp only [Config.stop?, Config.finished?, Config.pause?]
  change (step (hooks w n) (.ret (.vals vs), .argTail [] :: stack) >>= Machine.run n) s = _
  rw [M.bind_apply, stepState s]

private theorem args_probe (vs : List Val) (s : State w) (n count : Nat) :
    Machine.run (W := w) n (.ret (.vals vs), List.replicate count (.argTail [])) s =
      if count < n then .ok (.vals vs) s else .fuel := by
  induction count generalizing n with
  | zero => cases n <;> rfl
  | succ count ih =>
    rw [List.replicate_succ]
    cases n with
    | zero => rfl
    | succ n =>
      rw [args_tail_step]
      simp only [Nat.succ_lt_succ_iff]
      exact ih n

private theorem args_budget {m n : Nat} {vs ws : List Val} {s t : State w}
    (same : ∀ k, Machine.run (W := w) (m+1) (.ret (.vals vs), k) s =
      Machine.run (W := w) (n+1) (.ret (.vals ws), k) t) :
    m = n ∧ vs = ws ∧ s = t := by
  have result : Res.ok (.vals vs : Ret) s = .ok (.vals ws) t := by
    have h := same []
    change Res.ok (.vals vs : Ret) s = Res.ok (.vals ws) t at h
    exact h
  cases result
  rcases Nat.lt_trichotomy m n with h | h | h
  · have bad := same (List.replicate (m+1) (.argTail []))
    simp [args_probe, Nat.succ_lt_succ_iff, h] at bad
  · exact ⟨h, rfl, rfl⟩
  · have bad := same (List.replicate (n+1) (.argTail []))
    simp [args_probe, Nat.succ_lt_succ_iff, h] at bad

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

private theorem args_pause_under {c : Config} (hc : c.finished? = (none : Option (M w Ret)))
    (i : List Frame) :
    (c.under i).pause? (W := w) = (c.pause? (W := w)).map fun (read, fs) => (read, fs ++ i) := by
  obtain ⟨ctrl, p⟩ := c
  cases ctrl <;> try rfl
  case ret r =>
    cases p with
    | nil => contradiction
    | cons f tail =>
      cases r <;> try rfl
      case vals vs =>
        match vs with
        | [] | _ :: _ :: _ => rfl
        | [_] =>
          cases f <;> try rfl
          case primArgs op => cases op <;> rfl
  case stmt env st =>
    cases st <;> try rfl
    case expr a =>
      cases a <;> try rfl
      case prim op args =>
        cases op <;> try rfl
        case await target =>
          match args with
          | [] => rfl
          | x :: xs =>
            cases x <;> try rfl
            case var => cases xs <;> cases target <;> rfl

private theorem args_cut_aux (callee : Val) (a : Use)
    (c : Config) (n : Nat) (s : State w) :
    (∃ vs m t,
      seek n (c.under [.callArgs callee .undef, a.frame]) s =
        seek (m+1) (.ret (.vals vs), [.callArgs callee .undef, a.frame]) t ∧
      ∀ i, Machine.run n (c.under i) s = Machine.run (m+1) (.ret (.vals vs), i) t) ∨
    (∃ r, seek n (c.under [.callArgs callee .undef, a.frame]) s = .over r ∧
      ∀ vs t, Machine.run n c s ≠ .ok (.vals vs) t) := by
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
        | vals vs => exact .inl ⟨vs, n, s, rfl, fun _ => rfl⟩
        | _ =>
          right
          cases a <;> match n with
            | 0 | 1 | _+2 => exact ⟨_, rfl, fun _ _ h => by cases h⟩
    | none =>
      cases hp : c.pause? (W := w) with
      | some p =>
        obtain ⟨read, fs⟩ := p
        right
        rw [seek]
        simp only [Config.stop?, Config.finished?_under hc, args_pause_under hc, hp, Option.map]
        refine ⟨_, rfl, ?_⟩
        intro vs t
        rw [Machine.run]
        simp only [Config.stop?, hc, hp, map_eq_pure_bind, M.bind_apply]
        cases read s <;> intro bad <;> cases bad
      | none =>
        have advance (i : List Frame) : Machine.run (n+1) (c.under i) s =
            (step (hooks w n) c >>= fun d => Machine.run n (d.under i)) s := by
          rw [Machine.run]
          unfold Config.stop?
          rw [Config.finished?_under hc, args_pause_under hc, hp]
          change (step (hooks w n) (c.under i) >>= Machine.run n) s = _
          rw [step_under _ _ _ hc, map_eq_pure_bind, bind_assoc]
          simp only [pure_bind]
        have away : boundary (c.under [.callArgs callee .undef, a.frame]) = none :=
          no_boundary hc _ _
        rw [seek]
        simp only [Config.stop?, Config.finished?_under hc, args_pause_under hc, hp,
          Option.map, away, step_under _ _ _ hc, map_eq_pure_bind, M.bind_apply]
        have bare := advance []
        simp only [Config.under, List.append_nil] at bare
        cases h : step (hooks w n) c s with
        | ok d t =>
          rcases ih d t with ⟨vs, m, u, hit, same⟩ | ⟨r, done, miss⟩
          · left
            refine ⟨vs, m, u, hit, fun i => ?_⟩
            rw [advance]
            simp only [M.bind_apply, h]
            exact same i
          · right
            refine ⟨r, done, fun vs u => ?_⟩
            rw [bare]
            simp only [M.bind_apply, h]
            exact miss vs u
        | _ =>
          right
          refine ⟨_, rfl, fun vs u => ?_⟩
          rw [bare]
          simp only [M.bind_apply, h]
          intro bad
          cases bad

private theorem arguments {e e' : Env} {args : List Expr} {a b : Use}
    (sameArgs : MachineScope.SameArgs w e e' args)
    (ret : OrderedGlobalRead.Returns w [a.frame] [b.frame]) (callee : Val) (n : Nat) :
    evalOpen dispatch n (.args e args, [.callArgs callee .undef, a.frame]) =
      evalOpen dispatch n (.args e' args, [.callArgs callee .undef, b.frame]) := by
  funext s
  have same (i : List Frame) :
      Machine.run n (.args e args, i) s = Machine.run n (.args e' args, i) s :=
    congrFun (sameArgs ⟨fun _ _ => rfl, fun _ _ => rfl⟩ n) s
  have cut (env : Env) (use : Use) := args_cut_aux callee use (.args env args, []) n s
  simp only [Config.under, List.nil_append] at cut
  rcases cut e a with ⟨vs, m, t, hit, run⟩ | ⟨r, done, miss⟩
  · rcases cut e' b with ⟨ws, p, u, hit', run'⟩ | ⟨r, done, miss'⟩
    · have agreeAt (i : List Frame) := (run i).symm.trans ((same i).trans (run' i))
      have budget := args_budget agreeAt
      obtain ⟨rfl, rfl, rfl⟩ := budget
      change (seek n (.args e args, [.callArgs callee .undef, a.frame]) s).run dispatch =
        (seek n (.args e' args, [.callArgs callee .undef, b.frame]) s).run dispatch
      rw [hit, hit']
      exact congrFun (invoke dispatch ret callee vs (m+1)) t
    · exact False.elim (miss' vs t ((same []).symm.trans (run [])))
  · rcases cut e' b with ⟨vs, m, t, hit', run'⟩ | ⟨r', done', miss'⟩
    · exact False.elim (miss vs t ((same []).trans (run' [])))
    · have ordinary :
          (Machine.run n (.args e args, [.callArgs callee .undef, a.frame]) : M w Ret) =
            Machine.run n (.args e' args, [.callArgs callee .undef, b.frame]) :=
        sameArgs (MachineScope.ReturnsArgs.call ret callee .undef) n
      have flow :
          ((Machine.run n (.args e args, [.callArgs callee .undef, a.frame]) >>= Ret.flow?) s) =
            ((Machine.run n (.args e' args, [.callArgs callee .undef, b.frame]) >>= Ret.flow?) s) :=
        congrFun (congrArg (fun run => run >>= Ret.flow?) ordinary) s
      have left : evalOpen dispatch n (.args e args, [.callArgs callee .undef, a.frame]) s =
          ((Machine.run n (.args e args, [.callArgs callee .undef, a.frame]) >>= Ret.flow?) s) := by
        change (seek n (.args e args, [.callArgs callee .undef, a.frame]) s).run dispatch = _
        rw [done]
        simp only [Split.run]
        have h := seek_machine n (.args e args, [.callArgs callee .undef, a.frame]) s
        rw [done] at h
        simpa only [Split.run] using h
      have right : evalOpen dispatch n (.args e' args, [.callArgs callee .undef, b.frame]) s =
          ((Machine.run n (.args e' args, [.callArgs callee .undef, b.frame]) >>= Ret.flow?) s) := by
        change (seek n (.args e' args, [.callArgs callee .undef, b.frame]) s).run dispatch = _
        rw [done']
        simp only [Split.run]
        have h := seek_machine n (.args e' args, [.callArgs callee .undef, b.frame]) s
        rw [done'] at h
        simpa only [Split.run] using h
      exact left.trans (flow.trans right.symm)

private theorem named {e e' : Env} {args : List Expr} {a b : Use} {f : Name}
    (ret : OrderedGlobalRead.Returns w [a.frame] [b.frame])
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : MachineScope.SameArgs w e e' args)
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
      | succ n => exact arguments dispatch inputs ret v n
    · intro v
      cases a <;> cases b <;> match n with
        | 0 | 1 | _+2 => rfl

theorem declaration {e e' : Env} {f x : Name} {args : List Expr}
    (dest : e.vars.lookup x = e'.vars.lookup x)
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : MachineScope.SameArgs w e e' args)
    (n : Nat) :
    exec dispatch (n+2) e (.decl .const x (.call (.var f) args)) =
      exec dispatch (n+2) e' (.decl .const x (.call (.var f) args)) := by
  exact named dispatch (a := .bindResult e x) (b := .bindResult e' x)
    ⟨OrderedGlobalRead.finish dest .const, fun m _ => by cases m <;> rfl⟩ callee inputs n

theorem expression {e e' : Env} {f : Name} {args : List Expr}
    (callee : e.vars.lookup f = e'.vars.lookup f)
    (inputs : MachineScope.SameArgs w e e' args)
    (n : Nat) :
    exec dispatch (n+2) e (.expr (.call (.var f) args)) =
      exec dispatch (n+2) e' (.expr (.call (.var f) args)) :=
  named dispatch (a := .discard) (b := .discard)
    ⟨fun _ _ => rfl, fun _ _ => rfl⟩ callee inputs n


/-- Identical scopes need no restriction. When the scope changes,
ordinary statements use the machine check; open calls need a proof
that also tracks the budget at which the handler is invoked. -/
def supported : Stmt → Bool
  | .decl .const _ (.call (.var _) args) | .expr (.call (.var _) args) =>
      (MachineScope.Args.check args).isSome
  | .decl .const _ (.call ..) | .expr (.call ..) => false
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
  · exact declaration dispatch (agree.vars _ (by simp [Stmt.free]))
      (agree.vars _ (by simp [Stmt.free, Expr.free]))
      (by
        obtain ⟨⟨args⟩, _⟩ := Option.isSome_iff_exists.mp ok
        exact args.eval (agree.mono fun x hx => by simp [Stmt.free, Expr.free, hx])) n
  · exact expression dispatch (agree.vars _ (by simp [Stmt.free, Expr.free]))
      (by
        obtain ⟨⟨args⟩, _⟩ := Option.isSome_iff_exists.mp ok
        exact args.eval (agree.mono fun x hx => by simp [Stmt.free, Expr.free, hx])) n
  · contradiction
  · contradiction
  · rename_i _ _ noDecl noExpr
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

module

public import Operations.MachineOuterOrdered
public import Operations.MachineSites
public import Operations.MachinePrivate
public import EsmSplit.CoreJS.StateMatch

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachinePrivate

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink MachineOuter

variable {w : World} {d : Display} {p : Program} {n : Nat}

/-- A cut on the actual linked environments. The argument expression
has finished, so the pending call records its own residual budget. -/
structure Request (l : CheckedLink p w d) (n : Nat) where
  call : Pending
  state : State w
  root : l.ready.region = 0
  reached : ∃ pre stmt env s,
    OrderedMachine.active l = pre ++ (call.id, stmt, env) :: call.rest ∧
    Machine.runUnits (n+2) pre l.ready = .ok () s ∧
    inspectStmt (n+2) env stmt { s with region := call.id + 1 } = .atCall call.site call.spare state

variable {l : CheckedLink p w d}

theorem Request.before (a : Request l n) :
    beforeJobs w d (n+2) p = a.call.invoke Machine.call (n+2) a.state := by
  obtain ⟨pre, stmt, env, s, cut, ran, found⟩ := a.reached
  simp only [beforeJobs, M.bind_apply, l.equation]
  rw [OrderedMachine.filter_inert n _ _ a.root]
  change Machine.runUnits (n+2) (OrderedMachine.active l) l.ready = _
  rw [cut, ← MachineOuter.run_machine, MachineOuter.append, MachineOuter.run_machine,
    M.bind_apply, ran]
  change MachineOuter.run Machine.call (n+2) ((a.call.id, stmt, env) :: a.call.rest) s = _
  rw [MachineOuter.run, M.bind_apply, inRegion_result]
  unfold MachineOuter.exec
  rw [found]
  simp only [Split.run, Pending.invoke, Pending.continueWith, M.bind_apply, modifyState]
  cases a.call.site.resume a.call.spare
    (Machine.call a.call.spare a.call.site.callee .undef a.call.site.args) a.state <;> rfl

theorem Request.program (a : Request l n) :
    Machine.runProgram w d (n+2) p =
      MachineSites.checkpoint (n+2) (a.call.invoke Machine.call (n+2) a.state) := by
  rw [← a.before]
  exact MachineCheckpoint.finish w d (n+2) p

/-- An exhausted dispatch propagates through the pending use at any residual
budget. No destination, suffix, or queue condition is needed. -/
theorem Request.exhausted (a : Request l n)
    (stopped : Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state = .fuel) :
    Machine.runProgram w d (n+2) p = .fuel := by
  rw [a.program]
  simp only [Pending.invoke, Pending.continueWith, CallSite.resume, Use.resume,
    map_eq_pure_bind, guarded, attempt, M.bind_apply, stopped]
  rfl

/-- Only a normal reply publishes the result, resets the region and enters the suffix. -/
def Action.publish (action : Action) (result : Addr) (reply : Res w Val) : Res w Unit :=
  reply.bindM fun v s => action.finish v {s.assign result v with region := 0}

/-- This continuation preserves replay independently of the budgets that produced
the replies. A suffix throw retains its complete state and pending jobs. -/
theorem Suffix.publish_replay {hidden result : Addr} {units : List LinkedUnit} {action : Action}
    (tail : Suffix hidden result units action) (apart : hidden ≠ result) (flag : Val) (reply : Res w Val) :
    action.publish result (replay hidden flag reply) = replay hidden flag (action.publish result reply) := by
  cases reply with
  | ok v s =>
    change action.finish v { (s.assign hidden flag).assign result v with region := 0 } = _
    rw [State.assign_comm _ _ _ _ _ apart]
    exact tail.commutes { s.assign result v with region := 0 } v flag
  | _ => rfl

/-- Factor the actual reached program through its own dispatch and suffix
budgets. The dispatch frame need only keep the public destination allocated. -/
theorem Request.resume (a : Request l (n+13)) {env : Env} {x : Name} {action : Action}
    {result hidden : Addr} (enough : 3 ≤ a.call.spare)
    (bind : a.call.site.use = .bindResult env x) (dest : env.vars.lookup x = some result)
    (tail : Suffix hidden result a.call.rest action)
    (valid : ReturnsTo result (Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state)) :
    beforeJobs w d (n+15) p = action.publish result
      (Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state) := by
  rw [a.before, Pending.invoke, Pending.reply enough, M.bind_apply]
  cases h : Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state <;> try rfl
  case ok v s =>
    rw [h] at valid
    obtain ⟨cell, bound⟩ := Option.isSome_iff_exists.mp (show (s.cellAt result).isSome = true from valid)
    let after := { s.assign result v with region := 0 }
    have live : after.cellAt result = some ⟨some v, cell.mutable⟩ := by
      change (s.assign result v).cellAt result = _
      rw [State.cellAt_assign_self, bound]
      rfl
    simp only [M.bind_apply, bind, Use.accept, initVar, dest, setCell, modifyState]
    change MachineOuter.run Machine.call (n+15) a.call.rest after = _
    rw [MachineOuter.run_machine, tail.run rfl live]
    rfl

/-- A returned value is initialized and then re-read by the throwing
suffix. No checkpoint changes the thrown state. -/
theorem Request.raiseResult (a : Request l (n+13)) {env : Env} {x : Name} {id : Nat}
    {result hidden : Addr} {v : Val} {s : State w} {cell : Binding}
    (enough : 3 ≤ a.call.spare)
    (bind : a.call.site.use = .bindResult env x) (dest : env.vars.lookup x = some result)
    (tail : Suffix hidden result a.call.rest (.raiseResult id))
    (reply : Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state = .ok v s)
    (bound : s.cellAt result = some cell) :
    Machine.runProgram w d (n+15) p = .throw v { s.assign result v with region := id+1 } := by
  have live : ReturnsTo result (Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state) := by
    simp [reply, ReturnsTo, bound]
  rw [MachineCheckpoint.finish, a.resume enough bind dest tail live, reply]
  rfl

def request (l : CheckedLink p w d) (n count : Nat) : Except String (Request l n) := do
  let .isTrue root := (inferInstance : Decidable (l.ready.region = 0)) | throw "not at root"
  let rows := OrderedMachine.active l
  let pre := rows.take count
  match cut : rows.drop count with
  | [] => throw "missing call"
  | (id, stmt, env) :: rest =>
    match ran : Machine.runUnits (n+2) pre l.ready with
    | .ok () s =>
      match found : inspectStmt (n+2) env stmt { s with region := id+1 } with
      | .atCall site fuel t =>
        return ⟨⟨id, site, fuel, rest⟩, t, root, pre, stmt, env, s,
          (List.take_append_drop count rows).symm.trans (congrArg (pre ++ ·) cut), ran, found⟩
      | _ => throw "missing outer call"
    | _ => throw "incomplete prefix"

/-- A checked result binding and the exact singleton suffix. Retain the
actual budget and reply of this side; neither is inferred from its peer. -/
structure Ending (a : Request l (n+13)) where
  result : Addr
  id : Nat
  value : Val
  returned : State w
  runs : Machine.runProgram w d (n+15) p =
    .throw value { returned.assign result value with region := id+1 }

def ending (a : Request l (n+13)) (hidden : Addr) : Except String (Ending a) := do
  let .isTrue enough := (inferInstance : Decidable (3 ≤ a.call.spare)) | throw "short resumption"
  match bind : a.call.site.use with
  | .discard => throw "missing destination"
  | .bindResult env x =>
    match dest : env.vars.lookup x with
    | none => throw "unresolved result"
    | some result =>
      let some ⟨.raiseResult id, tail⟩ := describe hidden result a.call.rest
        | throw "expected exactly throw result"
      match reply : Machine.call a.call.spare a.call.site.callee .undef a.call.site.args a.state with
      | .ok value t =>
        match bound : t.cellAt result with
        | some _ => return ⟨result, id, value, t, a.raiseResult enough bind dest tail reply bound⟩
        | none => throw "missing result cell"
      | _ => throw "call did not return"

variable {q : Program} {r : CheckedLink q w d} {m : Nat} {a : Request l (n+13)} {b : Request r (m+13)}

theorem Ending.compare (left : Ending a) (right : Ending b) (hidden : Addr) (flag : Val)
    (apart : hidden ≠ left.result) (dest : right.result = left.result)
    (same : right.id = left.id) (equal : right.value = left.value)
    (state : right.returned = left.returned.assign hidden flag) :
    Machine.runProgram w d (m+15) q = replay hidden flag (Machine.runProgram w d (n+15) p) := by
  rw [left.runs, right.runs, dest, same, equal, state, State.assign_comm _ _ _ _ _ apart]
  rfl

def compare [DecidableEq w.σ] (left : Ending a) (right : Ending b) (hidden : Addr) (flag : Val) :
    Except String (PLift (Machine.runProgram w d (m+15) q =
      replay hidden flag (Machine.runProgram w d (n+15) p))) := do
  let .isTrue same := (inferInstance : Decidable (hidden ≠ left.result ∧ right.result = left.result ∧
    right.id = left.id ∧ right.value = left.value)) | throw "different public result"
  let some ⟨state⟩ := StateMatch.state right.returned (left.returned.assign hidden flag)
    | throw "other reply effects"
  return ⟨left.compare right hidden flag same.1 same.2.1 same.2.2.1 same.2.2.2 state⟩

end EsmSplit.Approaches.Operations.MachinePrivate

end

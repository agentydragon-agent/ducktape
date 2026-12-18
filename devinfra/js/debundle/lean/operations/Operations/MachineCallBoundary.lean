module

public import Operations.MachineSites

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineCallBoundary

open CoreJS CoreJS.Machine

variable {w : World}

/-- Stop after evaluating all arguments. Requiring the entire frame stack
keeps a nested call inside an operand from becoming the open request. -/
structure Request (w : World) where
  env : Env
  dest : Name
  callee : Val
  args : List Val
  state : State w
  spare : Nat

def Request.config (a : Request w) : Config :=
  (.ret (.vals a.args), [.callArgs a.callee .undef, .declStmt a.env .const a.dest])

def Request.dispatch (a : Request w) : M w Val :=
  Machine.call (a.spare + 3) a.callee .undef a.args

/-- Each step uses the remaining bound, including nested calls. -/
inductive StepsTo (remaining : Nat) (target : Config) (endState : State w) : Nat → Config → State w → Prop where
  | here : StepsTo remaining target endState remaining target endState
  | next {n : Nat} {c c' : Config} {s t : State w}
      (running : c.stop? = (none : Option (M w Ret)))
      (moved : step (Machine.hooks w n) c s = .ok c' t)
      (later : StepsTo remaining target endState n c' t) : StepsTo remaining target endState (n + 1) c s

variable {a : Request w} {fuel : Nat} {cfg : Config} {s : State w}

theorem StepsTo.run (h : StepsTo remaining target endState fuel cfg s) :
    Machine.run fuel cfg s = Machine.run remaining target endState := by
  induction h with
  | here => rfl
  | @next n c _ start _ running moved _ ih =>
    rw [Machine.run, running]
    change (step (Machine.hooks w n) c >>= Machine.run n) start = _
    simp only [M.bind_apply, moved]
    exact ih

abbrev Reached (a : Request w) := StepsTo (a.spare + 4) a.config a.state

theorem Reached.run (h : Reached a fuel cfg s) :
    Machine.run fuel cfg s = Machine.run (a.spare + 4) a.config a.state := StepsTo.run h

theorem StepsTo.finishDecl {k : Nat} {atSite : Config} {here : State w}
    {outer destEnv : Env} {x dest : Name} {rhs : Expr} {dispatch : M w Val}
    (hit : StepsTo (k + 4) atSite here fuel (.stmt outer (.decl .const x rhs), []) s)
    (running : atSite.stop? = (none : Option (M w Ret)))
    (takeStep : step (Machine.hooks w (k + 3)) atSite =
      (Next.over [.declStmt destEnv .const dest] <$> guarded (do give (.val (← dispatch))))) :
    Machine.execStmt fuel outer (.decl .const x rhs) s =
      (dispatch >>= fun v => initVar destEnv dest v >>= fun _ => pure .normal) here := by
  have cut : Machine.execStmt fuel outer (.decl .const x rhs) s =
      (Machine.run (k + 4) atSite >>= Ret.flow?) here := by
    simp only [Machine.execStmt, M.bind_apply, hit.run]
  refine cut.trans ?_
  rw [Machine.run, running]
  change ((step (Machine.hooks w (k+3)) atSite >>= Machine.run (k+3)) >>= Ret.flow?) here = _
  rw [takeStep]
  exact congrFun (MachineSites.applyCall destEnv dest dispatch k) here

theorem Reached.initializer {env : Env} {x : Name} {f : Expr} {args : List Expr}
    (h : Reached a fuel (.stmt env (.decl .const x (.call f args)), []) s) :
    Machine.execStmt fuel env (.decl .const x (.call f args)) s =
      (a.dispatch >>= fun v => initVar a.env a.dest v >>= fun _ => pure .normal) a.state := by
  apply StepsTo.finishDecl h _ rfl
  unfold Request.config
  cases a.args with
  | nil => rfl
  | cons _ rest => cases rest <;> rfl

/-- A lexical callee and a numeric literal reach dispatch in nine steps.
Neither operand changes the state or invokes a nested handler. -/
theorem Reached.number {env : Env} {f : Name} {callee : Val}
    (read : readVar env f s = .ok callee s) (x : Name) (arg : Float) (n : Nat) :
    Reached ⟨env, x, callee, [.num arg], s, n⟩ (n + 13)
      (.stmt env (.decl .const x (.call (.var f) [.num arg])), []) s := by
  let dest := Machine.Frame.declStmt env .const x
  refine .next rfl rfl (.next rfl rfl ?_)
  refine .next rfl (MachineSites.read_ok read [.callCallee env [.num arg], dest]) ?_
  refine .next rfl rfl (.next rfl rfl (.next rfl rfl ?_))
  exact .next rfl rfl (.next rfl rfl (.next rfl rfl .here))

def boundary : (n : Nat) → (c : Config) → (s : State w) →
    Option { a : Request w // Reached a n c s }
  | n + 4, (.ret (.vals args), [.callArgs callee .undef, .declStmt env .const x]), t =>
    some ⟨⟨env, x, callee, args, t, n⟩, .here⟩
  | _, _, _ => none

/-- A failed operand may throw or stop before reaching the requested frame.
Keep the result of the steps already taken. -/
inductive Search (P : Type) (fuel : Nat) (c : Config) (s : State w) where
  | found (value : P)
  | ended (reason : String) (result : Res w Ret) (ran : Machine.run fuel c s = result)

def searchWith {α : Type} {ticks : α → Nat} {target : α → Config} {finish : α → State w}
    (recognize : ∀ n c s, Option {a : α // StepsTo (ticks a) (target a) (finish a) n c s})
    (short : Nat → Config → Bool) : (n : Nat) → (c : Config) → (s : State w) →
    Except String (Search {a : α // StepsTo (ticks a) (target a) (finish a) n c s} n c s)
  | 0, _, _ => .ok (.ended "initializer exhausted fuel" .fuel rfl)
  | n+1, c, s => do
    if let some a := recognize (n+1) c s then return .found a
    if short (n+1) c then throw "insufficient fuel at request"
    match running : c.stop? (W := w) with
    | some stop => return .ended "initializer stopped before dispatch" (stop s) (by rw [Machine.run, running])
    | none =>
      have next : Machine.run (n+1) c s = (step (Machine.hooks w n) c s).bindM (Machine.run n) := by
        rw [Machine.run, running]; exact M.bind_result _ _ _
      match moved : step (Machine.hooks w n) c s with
      | .ok c' t =>
        match ← searchWith recognize short n c' t with
        | .found ⟨a, later⟩ => return .found ⟨a, .next running moved later⟩
        | .ended why result ran => return .ended why result (by simpa only [moved, Res.bindM, ran] using next)
      | .throw v t => return .ended "initializer step failed" (.throw v t) (by rw [next, moved]; rfl)
      | .unknown why t => return .ended "initializer step failed" (.unknown why t) (by rw [next, moved]; rfl)
      | .fuel => return .ended "initializer step failed" .fuel (by rw [next, moved]; rfl)
      | .violated p => return .ended "initializer step failed" (.violated p) (by rw [next, moved]; rfl)

def locateWith {α : Type} {ticks : α → Nat} {target : α → Config} {finish : α → State w}
    (recognize : ∀ n c s, Option {a : α // StepsTo (ticks a) (target a) (finish a) n c s})
    (n : Nat) (c : Config) (s : State w) : Except String {a : α // StepsTo (ticks a) (target a) (finish a) n c s} := do
  match ← searchWith recognize (fun _ _ => false) n c s with
  | .found a => return a
  | .ended why _ _ => throw why

def locate (n : Nat) (c : Config) (s : State w) : Except String {a : Request w // Reached a n c s} :=
  locateWith boundary n c s

/-- A literal-key read stopped after evaluating its receiver and key. -/
structure ReadRequest (w : World) where
  env : Env
  dest : Name
  receiver : Val
  key : String
  state : State w
  spare : Nat

def ReadRequest.config (a : ReadRequest w) : Config :=
  (.ret (.val (.str (.text a.key))), [.getKey a.receiver, .declStmt a.env .const a.dest])

def ReadRequest.dispatch (a : ReadRequest w) : M w Val :=
  getProp (Machine.call (a.spare + 3)) a.receiver (.str (.text a.key))

def readBoundary : (n : Nat) → (c : Config) → (s : State w) →
    Option {a : ReadRequest w // StepsTo (a.spare + 4) a.config a.state n c s}
  | n + 4, (.ret (.val (.str (.text key))), [.getKey base, .declStmt env .const x]), t =>
    some ⟨⟨env, x, base, key, t, n⟩, .here⟩
  | _, _, _ => none

def findRead (fuel : Nat) (env : Env) (dest : Name) (base : Expr) (key : String) (s : State w) :=
  locateWith readBoundary fuel (.stmt env (.decl .const dest (.get base (.str (.text key)))), []) s

theorem ReadRequest.initializer {a : ReadRequest w} {env : Env} {dest : Name} {rhs : Expr}
    (h : StepsTo (a.spare + 4) a.config a.state fuel (.stmt env (.decl .const dest rhs), []) s) :
    Machine.execStmt fuel env (.decl .const dest rhs) s =
      (a.dispatch >>= fun v => initVar a.env a.dest v >>= fun _ => pure .normal) a.state := by
  exact StepsTo.finishDecl h rfl rfl

open CoreJS.LinkedBehavior

variable {p : Program} {d : Display} {n : Nat}

/-- The first call starts at the active schedule. Subsequent calls start
at the remaining units in the state produced by the previous reply. -/
structure Segment (n : Nat) (units : List LinkedUnit) (start : State w) where
  pre : List LinkedUnit
  id : Nat
  env : Env
  dest : Name
  callee : Expr
  args : List Expr
  rest : List LinkedUnit
  prior : State w
  request : Request w
  split : units = pre ++ (id, .decl .const dest (.call callee args), env) :: rest
  ran : Machine.runUnits (n+2) pre start = .ok () prior
  hit : Reached request (n+2) (.stmt env (.decl .const dest (.call callee args)), [])
    {prior with region := id + 1}

def findSegment (n count : Nat) (units : List LinkedUnit) (start : State w) :
    Except String (Segment n units start) := do
  let pre := units.take count
  match shape : units.drop count with
  | (id, .decl .const x (.call f args), env) :: rest =>
    match ran : Machine.runUnits (n+2) pre start with
    | .ok () t =>
      let ⟨a, hit⟩ ← locate (n+2) (.stmt env (.decl .const x (.call f args)), []) {t with region := id + 1}
      return ⟨pre, id, env, x, f, args, rest, t, a,
        (List.take_append_drop count units).symm.trans (congrArg (pre ++ ·) shape), ran, hit⟩
    | _ => throw "initializer prefix did not complete"
  | _ => throw "expected direct const call"

variable {units : List LinkedUnit} {start : State w}

/-- A const destination and the exact state reached before dispatch. -/
structure ReplySite (w : World) where
  env : Env
  dest : Name
  state : State w

abbrev Request.site (a : Request w) : ReplySite w := ⟨a.env, a.dest, a.state⟩
abbrev ReadRequest.site (a : ReadRequest w) : ReplySite w := ⟨a.env, a.dest, a.state⟩

-- Keep the existing unfolding equation for Segment.resume: clients rewrite
-- the destination and suffix below the bind with `simp only [Segment.resume, …]`.
set_option quotPrecheck false in
local notation "resumeDecl " env:arg dest:arg s:arg fuel:arg rest:arg reply:arg =>
  (do
    let v ← reply
    initVar env dest v
    modifyState fun t => {t with region := 0}
    Machine.runUnits fuel rest) s

/-- Only a normal reply binds the destination and resumes the linked suffix. -/
def ReplySite.resume (a : ReplySite w) (n : Nat) (rest : List LinkedUnit) (reply : M w Val) : Res w Unit :=
  resumeDecl a.env a.dest a.state (n+2) rest reply

def Segment.resume (c : Segment n units start) (reply : M w Val) : Res w Unit :=
  resumeDecl c.request.env c.request.dest c.request.state (n+2) c.rest reply

theorem ReplySite.run (a : ReplySite w) {pre rest : List LinkedUnit} {id : Nat}
    {env : Env} {dest : Name} {rhs : Expr} {prior : State w} {dispatch : M w Val}
    (split : units = pre ++ (id, .decl .const dest rhs, env) :: rest)
    (ran : Machine.runUnits (n+2) pre start = .ok () prior)
    (hit : Machine.execStmt (n+2) env (.decl .const dest rhs) {prior with region := id+1} =
      (dispatch >>= fun v => initVar a.env a.dest v >>= fun _ => pure .normal) a.state) :
    Machine.runUnits (n+2) units start = a.resume n rest dispatch := by
  conv => lhs; rw [split, MachineExchange.append, M.bind_apply, ran]
  simp only [Machine.runUnits, CoreJS.inRegion, M.bind_apply, modifyState]
  rw [hit]
  simp only [ReplySite.resume, M.bind_apply, modifyState]
  cases dispatch a.state with
  | ok v t =>
    simp only
    cases initVar a.env a.dest v t <;> rfl
  | _ => rfl

theorem Segment.run (c : Segment n units start) :
    Machine.runUnits (n+2) units start = c.resume c.request.dispatch :=
  c.request.site.run c.split c.ran c.hit.initializer

theorem ReadRequest.run (a : ReadRequest w) {pre rest : List LinkedUnit} {id : Nat}
    {env : Env} {dest : Name} {rhs : Expr} {prior : State w}
    (split : units = pre ++ (id, .decl .const dest rhs, env) :: rest)
    (ran : Machine.runUnits (n+2) pre start = .ok () prior)
    (hit : StepsTo (a.spare+4) a.config a.state (n+2)
      (.stmt env (.decl .const dest rhs), []) {prior with region := id+1}) :
    Machine.runUnits (n+2) units start = a.site.resume n rest a.dispatch :=
  a.site.run split ran (a.initializer hit)

/-- Evidence for continuing after the returned reply and successful binding. -/
structure ReplyNext (a : ReplySite w) (n : Nat) (rest : List LinkedUnit) (reply : M w Val) where
  value : Val
  returned : State w
  bound : State w
  ok : reply a.state = .ok value returned
  assigned : initVar a.env a.dest value returned = .ok () bound
  later : Segment n rest {bound with region := 0}

def ReplySite.next (a : ReplySite w) (n : Nat) (rest : List LinkedUnit) (reply : M w Val) (count : Nat) :
    Except String (ReplyNext a n rest reply) :=
  match ok : reply a.state with
  | .ok v t =>
    match assigned : initVar a.env a.dest v t with
    | .ok () u => do
      let later ← findSegment n count rest {u with region := 0}
      return ⟨v, t, u, ok, assigned, later⟩
    | _ => .error "reply binding failed"
  | _ => .error "prior request did not return"

theorem ReplyNext.run {a : ReplySite w} {rest : List LinkedUnit} {reply : M w Val} (step : ReplyNext a n rest reply) :
    a.resume n rest reply = step.later.resume step.later.request.dispatch := by
  rw [← step.later.run]
  simp only [ReplySite.resume, M.bind_apply, step.ok, step.assigned, modifyState]

abbrev Next (c : Segment n units start) := ReplyNext c.request.site n c.rest

def Segment.next (c : Segment n units start) := c.request.site.next n c.rest

theorem Next.run {c : Segment n units start} {reply : M w Val} (step : Next c reply) :
    c.resume reply = step.later.resume step.later.request.dispatch := ReplyNext.run step

structure Cut (p : Program) (w : World) (d : Display) (n : Nat) where
  link : CheckedLink p w d
  root : link.ready.region = 0
  segment : Segment n (OrderedMachine.active link) link.ready

abbrev Cut.request (c : Cut p w d n) := c.segment.request
abbrev Cut.resume (c : Cut p w d n) := c.segment.resume

def findCall (link : CheckedLink p w d) (n count : Nat) : Except String (Cut p w d n) := do
  let .isTrue root := (inferInstance : Decidable (link.ready.region = 0)) | throw "not at root"
  return ⟨link, root, ← findSegment n count (OrderedMachine.active link) link.ready⟩

theorem Cut.before (c : Cut p w d n) :
    beforeJobs w d (n+2) p = c.resume c.request.dispatch := by
  simp only [beforeJobs, M.bind_apply, c.link.equation]
  rw [OrderedMachine.filter_inert n _ _ c.root]
  exact c.segment.run

theorem Cut.program (c : Cut p w d n) :
    Machine.runProgram w d (n+2) p =
      MachineSites.checkpoint (n+2) (c.resume c.request.dispatch) := by
  rw [← c.before]
  exact MachineCheckpoint.finish w d (n+2) p

end EsmSplit.Approaches.Operations.MachineCallBoundary

end

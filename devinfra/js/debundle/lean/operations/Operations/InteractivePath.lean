module

public import Operations.GraphTrace
public import Operations.MachineCallBoundary
public import EsmSplit.CoreJS.InteractivePath

@[expose] public section

namespace EsmSplit.Approaches.Operations.InteractivePath

open CoreJS CoreJS.LinkedBehavior CoreJS.InteractivePath CoreJS.InteractivePath.Schedule

/-- A production reply uses the dispatch from the reached configuration,
including its residual fuel. Reported primitive replies have no host effects. -/
def supply (dispatch : M w Val) : Reply → M w Val
  | .production => dispatch
  | .returned v => pure v.val
  | .raised v => throwVal v.val

/-- Finish the active schedule with the reply to the reached call. -/
def callPath {start : State w} (cut : MachineCallBoundary.Segment n rows start) : Tree w :=
  .ask (.call cut.request.callee .undef cut.request.args) cut.request.state fun r =>
    some (.finish (cut.resume (supply cut.request.dispatch r)))

/-- Expose a reached read and the call reached after binding its reply.
A stopped read is terminal. If a normal reply cannot reach the specified
call, keep the locator's refusal instead of running past the missing site. -/
def readCallPath (a : MachineCallBoundary.ReadRequest w) (n : Nat) (rest : List LinkedUnit)
    (gap : Nat) : Tree w :=
  .ask (.get a.receiver (.str a.key)) a.state fun r =>
    some (follow (supply a.dispatch r) (fun v t =>
      match a.site.next n rest (fun _ => .ok v t) gap with
      | .ok cut => callPath cut.later
      | .error why => .finish (.unknown (.model why) t)) a.state)

private theorem finish_eq {x r : Res w Unit} (h : Runs (.finish x) r) : x = r := by
  cases h <;> rfl

private theorem callPath_runs {start : State w} {cut : MachineCallBoundary.Segment n rows start}
    (h : Runs (callPath cut) r) : cut.resume cut.request.dispatch = r := by
  cases h with
  | ask present tail =>
    cases present
    exact finish_eq tail

/-- Following production through the reached read and call recovers the original suffix. -/
theorem readCallPath_runs {a : MachineCallBoundary.ReadRequest w}
    (h : Runs (readCallPath a n rest gap) r) : a.site.resume n rest a.dispatch = r := by
  cases h with
  | ask present tail =>
    cases present
    simp only [supply, follow] at tail
    cases got : a.dispatch a.state with
    | ok v t =>
      simp only [got] at tail
      cases located : a.site.next n rest (fun _ => .ok v t) gap with
      | error why => rw [located] at tail; cases tail
      | ok cut =>
        rw [located] at tail
        have pushed := cut.run.trans (callPath_runs tail)
        refine Eq.trans ?_ pushed
        unfold MachineCallBoundary.ReplySite.resume
        rw [M.bind_apply, got]
        rfl
    | _ =>
      simp only [got] at tail
      cases tail <;> simp [MachineCallBoundary.ReplySite.resume, M.bind_apply, got]

structure LinkedPath (p : Program) (w : World) (d : Display) (fuel : Nat) where
  link : CheckedLink p w d
  site : MachineCallBoundary.ReadRequest w
  budget : Nat
  enough : fuel = budget+2
  rest : List LinkedUnit
  gap : Nat
  reached : ∃ pre id dest rhs env prior,
    unitsOf link.linked = pre ++ (id, .decl .const dest rhs, env) :: rest ∧
    Machine.runUnits (budget+2) pre link.ready = .ok () prior ∧
    MachineCallBoundary.StepsTo (site.spare+4) site.config site.state (budget+2)
      (.stmt env (.decl .const dest rhs), []) {prior with region := id+1}

def LinkedPath.tree (a : LinkedPath p w d fuel) := readCallPath a.site a.budget a.rest a.gap

theorem LinkedPath.runs (a : LinkedPath p w d fuel) (h : Runs a.tree r) :
    beforeJobs w d fuel p = r := by
  obtain ⟨pre, id, dest, rhs, env, prior, split, ran, hit⟩ := a.reached
  rw [a.enough]
  simp only [beforeJobs, M.bind_apply, a.link.equation]
  exact (a.site.run split ran hit).trans (readCallPath_runs h)

def LinkedPath.fromRead (link : CheckedLink p w d) (a : MachineCallBoundary.ReadRequest w)
    {pre rest : List LinkedUnit} {id n : Nat} {env : Env} {dest : Name} {rhs : Expr} {prior : State w}
    (split : unitsOf link.linked = pre ++ (id, .decl .const dest rhs, env) :: rest)
    (ran : Machine.runUnits (n+2) pre link.ready = .ok () prior)
    (hit : MachineCallBoundary.StepsTo (a.spare+4) a.config a.state (n+2)
      (.stmt env (.decl .const dest rhs), []) {prior with region := id+1}) (gap : Nat) :
    LinkedPath p w d (n+2) :=
  ⟨link, a, n, rfl, rest, gap, pre, id, dest, rhs, env, prior, split, ran, hit⟩

/-- Locate the read in the linked schedule, keeping the actual prefix, scope and
remaining rows as witnesses for the production path. -/
def LinkedPath.readCall (link : CheckedLink p w d) (n skip gap : Nat) :
    Except String (LinkedPath p w d (n+2)) := do
  let rows := unitsOf link.linked
  match shape : rows.drop skip with
  | (id, .decl .const dest (.get base (.str (.text key))), env) :: _ =>
    match ran : Machine.runUnits (n+2) (rows.take skip) link.ready with
    | .ok () prior =>
      let ⟨a, hit⟩ ← MachineCallBoundary.findRead (n+2) env dest base key {prior with region := id+1}
      return LinkedPath.fromRead link a ((List.take_append_drop skip rows).symm.trans
        (congrArg (rows.take skip ++ ·) shape)) ran hit gap
    | _ => throw "read prefix did not complete"
  | _ => throw "expected a literal-key const read"

structure CheckedPaths (p q : Program) (w : World) (d : Display) (fuel : Nat)
    (answers : Event → List Reply) (globals : List Val) where
  source : LinkedPath p w d fuel
  target : LinkedPath q w d fuel
  names : List (Name × Addr)
  sourceExports : exports w p = some names
  targetExports : ∃ ns, exports w q = some ns ∧ names.Perm ns
  related : Related (protocol answers globals (names.map Prod.snd)) source.tree target.tree

/-- Check the admissible replies on independently reached paths and observe the
live entry exports. Equal names at different cells do not suffice. -/
def CheckedPaths.check (left : LinkedPath p w d fuel) (right : LinkedPath q w d fuel)
    (depth : Nat) (answers : Event → List Reply) (globals : List Val) (compare : Compare w) :
    Except String (CheckedPaths p q w d fuel answers globals) := do
  checkExported (exports w p) (exports w q) depth compare answers globals
    (fun _ => left.tree) (fun _ => right.tree) (fun names hs ht pair =>
      ⟨left, right, names, hs, ht, pair⟩)

variable {w : World} {p q : Program} {d : Display} {fuel : Nat} {answers : Event → List Reply} {globals : List Val}

theorem CheckedPaths.equivalent (c : CheckedPaths p q w d fuel answers globals) :
    Interaction.Equivalent (protocol answers globals (c.names.map Prod.snd)).contract step step
      c.source.tree c.target.tree := c.related.equivalent

theorem CheckedPaths.production (c : CheckedPaths p q w d fuel answers globals) :
    Related (protocol answers globals (c.names.map Prod.snd))
      (.finish (beforeJobs w d fuel p)) (.finish (beforeJobs w d fuel q)) := by
  obtain ⟨_, _, left, right, ends⟩ := productionBranch c.related
  rwa [c.source.runs left, c.target.runs right]

/-- The checked paths observe the installed module schedules before the FIFO drain. -/
theorem installed {state : GraphState} {actual : Except String Program} {output : Program}
    (c : CheckedPaths state.installed state.layout.installed w state.startupDisplay fuel answers globals)
    (files : state.CertifiedOutput actual output) :
    ∃ target : LinkedPath output w state.startupDisplay fuel,
      let spec := protocol answers globals (c.names.map Prod.snd)
      Interaction.Equivalent spec.contract step step c.source.tree target.tree ∧
      Interaction.Equivalent spec.contract step step target.tree c.source.tree ∧
      Related spec (.finish (beforeJobs w state.startupDisplay fuel state.installed))
        (.finish (beforeJobs w state.startupDisplay fuel output)) := by
  rw [files.target]
  exact ⟨c.target, c.equivalent, c.equivalent.symm, c.production⟩

end EsmSplit.Approaches.Operations.InteractivePath

end

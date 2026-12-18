module

public import Operations.GraphTrace
public import Operations.RequestSegment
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

/-- Each offset is relative to the rows left after the previous request.
Each row receives the original fuel, including rows after a reported reply. -/
def planTree (fuel : Nat) : List Nat → List LinkedUnit → State w → Tree w
  | [], rows, s => .finish (Machine.runUnits fuel rows s)
  | skip :: plan, rows, s =>
    match RequestSegment.inspect fuel rows s skip with
    | .error why => .finish (.unknown (.model why) s)
    | .ok (.ended result _) => .finish result
    | .ok (.ask cut) => .ask cut.event cut.state fun reply =>
      some (follow (cut.resume (supply cut.dispatch reply)) (fun _ => planTree fuel plan cut.rest) cut.state)

private theorem finish_eq {x r : Res w Unit} (h : Runs (.finish x) r) : x = r := by
  cases h <;> rfl

/-- Choosing production at every request recovers the machine execution on
the whole list, including a user exception before a later planned request. -/
theorem planTree_runs {plan : List Nat} {rows : List LinkedUnit} {s : State w}
    (h : Runs (planTree fuel plan rows s) result) : Machine.runUnits fuel rows s = result := by
  induction plan generalizing rows s with
  | nil => exact finish_eq h
  | cons skip plan ih =>
    cases found : RequestSegment.inspect fuel rows s skip with
    | error why => simp only [planTree, found] at h; cases h
    | ok view =>
      cases view with
      | ended r ran => exact ran.trans (finish_eq (by simpa only [planTree, found] using h))
      | ask cut =>
        simp only [planTree, found] at h
        cases h with
        | ask hit remaining =>
          cases hit
          rw [cut.run]
          exact follow_runs remaining (fun _ => Machine.runUnits fuel cut.rest) (fun _ _ tail => ih tail)

structure LinkedPath (p : Program) (w : World) (d : Display) (fuel : Nat) where
  link : CheckedLink p w d
  plan : List Nat

def LinkedPath.tree (a : LinkedPath p w d fuel) : Tree w :=
  planTree fuel a.plan (unitsOf a.link.linked) a.link.ready

theorem LinkedPath.runs (a : LinkedPath p w d fuel) (h : Runs a.tree r) :
    beforeJobs w d fuel p = r := by
  simp only [beforeJobs, M.bind_apply, a.link.equation]
  exact planTree_runs h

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
    (answers : Event → List Reply) (globals : List Val) (compare : Compare w) :
    Except String (CheckedPaths p q w d fuel answers globals) := do
  checkExported (exports w p) (exports w q) (max left.plan.length right.plan.length) compare answers globals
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

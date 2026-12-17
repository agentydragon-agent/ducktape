module

public import Operations.InitializerStore
public import Operations.InitializerWrapperCut
public import EsmSplit.CoreJS.StateMatch

@[expose] public section

namespace EsmSplit.Approaches.Operations.InitializerStore

open CoreJS CoreJS.LinkedBehavior MachineCallBoundary

/-- The results above the declaration frame, before binding its value or
running the suffix. Source and replacement have independent machine prefixes. -/
structure Comparison (q : Nat) where
  original : Res World.probe Val
  wrapped : Res World.probe Val
  projects : original = wrapped.put q #[] #[]
  safe : wrapped.Accessible [] (outside q) (SafeVal (outside q))

open JobObservation in
/-- A raw throw keeps the original FIFO and visible and retained heaps.
Queued work must itself avoid the hidden row; capture safety alone does
not establish that. A returning initializer cannot witness this result. -/
theorem Comparison.thrown {q} (c : Comparison q) {v t} (stopped : c.wrapped = .throw v t)
    (roots : ∀ j ∈ t.jobs, ∀ node ∈ j.nodes, outside q node) :
    c.original = .throw v (t.put q #[] #[]) ∧ snapshot (t.put q #[] #[]) v = snapshot t v := by
  have safe := c.safe
  rw [stopped] at safe
  refine ⟨c.projects.trans (congrArg (fun r : Res World.probe Val => r.put q #[] #[]) stopped), ?_⟩
  have held := view_put safe.2 safe.1 (fun _ h => h) (#[] : Array Obj) (#[] : Array CoreJS.Binding)
  simp only [snapshot, held, retainedView_eraseRow roots safe.2.closed (fun _ h => h)]
  rfl

/-- Compare the two actual linked prefixes at the same declaration. No
comparison of end states is used to infer the expression simulation. -/
def atSite {prior : InitializerOutput.ReadbackContext} (out : InitializerOutput.CheckedOutput prior)
    (site n : Nat) : Except String (Comparison (out.helperId.toNat + 1)) := do
  let q := out.helperId.toNat + 1
  let units := OrderedMachine.active out.beforeLink
  let some i := units.findIdx? (·.id == site) | throw "missing source initializer"
  let some u := units[i]? | throw "missing source unit"
  let .decl .const dest (.var x) := u.stmt | throw "expected a captured binding read"
  let .ok () pre := Machine.runUnits (n+12) (units.take i) out.beforeLink.ready |
    throw "source did not reach the declaration"
  let s := {pre with region := u.id + 1}
  let link ← checkLink out.next.installed
  let some j := (OrderedMachine.active link).findIdx? (·.id == site) | throw "missing replacement"
  let cut ← findCall link (n+10) j
  unless cut.segment.id == u.id && cut.segment.dest == dest do throw "different declaration"
  let t := cut.request.state
  let some ⟨row⟩ := StateMatch.probe s (t.put q #[] #[]) | throw "prefix differs outside helper row"
  let candidate := Expr.call cut.segment.callee cut.segment.args
  let some h := InitializerCallBody.ClosureAt.check t u.env (.var x) cut.segment.env candidate |
    throw "wrong helper or capture"
  unless cut.request.callee == .obj h.addr && cut.request.args.isEmpty do throw "different dispatch"
  let allowed := fun (node : HeapNode) => node.addr.region != q
  if away : t.region ≠ q then
    if caps : h.closed.nodes.all allowed then
      if ok : accessOk t [] allowed then
        have closed : h.closed.Safe (outside q) := by simpa [Env.Safe, allowed, outside] using List.all_eq_true.mp caps
        have access : Access [] (outside q) t := by simpa [allowed, outside] using accessOk_sound ok
        let both := named row away (Nat.zero_ne_add_one _) h closed access n
        return ⟨_, _, both.1, both.2⟩
  throw "private row is visible to the initializer"

end EsmSplit.Approaches.Operations.InitializerStore

end

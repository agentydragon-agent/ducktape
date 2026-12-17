module

public import Operations.GraphTrace
public import Operations.MachineCallBoundary
public import EsmSplit.CoreJS.InteractiveSchedule

@[expose] public section

namespace EsmSplit.Approaches.Operations.InteractivePath

open CoreJS CoreJS.LinkedBehavior CoreJS.InteractivePath CoreJS.InteractivePath.Schedule

/-- A production reply uses the dispatch from the reached configuration,
including its residual fuel. Reported primitive replies have no host effects. -/
private def supply (dispatch : M w Val) : Reply → M w Val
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

/-- Apply the checked relation to the exact reinstallation of the emitted
modules under the final presentation. Preserve all graph startup premises. -/
theorem installed {state : GraphState} {actual : Except String Program} {output : Program}
    {W : World} {n left right answers globals}
    (cert : Certificate state.installed state.layout.installed W state.startupDisplay
      n left right answers globals)
    (files : state.CertifiedOutput actual output) :
    ∃ target : CheckedLink output W state.startupDisplay,
      let p := protocol answers globals (cert.names.map Prod.snd)
      let a := path cert.source n left
      let b := path target n right
      Interaction.Equivalent p.contract step step a b ∧
      Interaction.Equivalent p.contract step step b a ∧
      Related p (.finish (runProgram W state.startupDisplay (n + 3) state.installed))
        (.finish (runProgram W state.startupDisplay (n + 3) output)) := by
  rw [files.target]
  exact ⟨cert.target, cert.equivalent, cert.equivalent.symm, cert.production⟩

end EsmSplit.Approaches.Operations.InteractivePath

end

module

public import Operations.MachineOuterRequests

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineOuter

open CoreJS

variable {w : World}

/-- Exactly the inputs visible to the outer dispatcher. The receiver is
always undefined. Neither the caller's scope nor the suffix is an input. -/
abbrev Request (w : World) := Nat × Val × List Val × State w

def Split.request : Split w → Option (Request w)
  | .over _ => none
  | .atCall a n s => some (n, a.callee, a.args, s)

/-- Even with zero ticks to resume, a handler can distinguish any two
requests. Fuel and promise violations escape before the next machine step. -/
theorem Split.request_eq {x y : Split w} (same : ∀ dispatch, x.run dispatch = y.run dispatch) :
    x.request = y.request := by
  classical
  cases x <;> cases y
  · rfl
  · have h := (same (fun _ _ _ _ _ => .fuel)).symm.trans (same (fun _ _ _ _ _ => .violated ""))
    exact absurd (show (Res.fuel : Res w Flow) = .violated "" from h) (by simp)
  · have h := (same (fun _ _ _ _ _ => .fuel)).trans (same (fun _ _ _ _ _ => .violated "")).symm
    exact absurd (show (Res.fuel : Res w Flow) = .violated "" from h) (by simp)
  · rename_i a n s b m t
    change some (n, a.callee, a.args, s) = some (m, b.callee, b.args, t)
    apply congrArg some
    apply Classical.byContradiction
    intro different
    let probe : Nat → Call w := fun k f _ vs u =>
      if (n, a.callee, a.args, s) = (k, f, vs, u) then .fuel else .violated ""
    have left : probe n a.callee .undef a.args s = .fuel := ite_eq_left rfl
    have right : probe m b.callee .undef b.args t = .violated "" := ite_eq_right different
    have h := same probe
    simp only [Split.run, CallSite.resume, map_eq_pure_bind, Machine.guarded, attempt, M.bind_apply,
      left, right] at h
    cases (show (Res.fuel : Res w Flow) = .violated "" from h)

/-- A row proof for arbitrary handlers preserves the observable request,
including the exact residual fuel, even when the stored scopes differ. -/
theorem inspect_request_eq {fuel : Nat} {e e' : Env} {u v : Stmt} {s t : State w}
    (same : ∀ dispatch, exec dispatch fuel e u s = exec dispatch fuel e' v t) :
    (inspectStmt fuel e u s).request = (inspectStmt fuel e' v t).request :=
  Split.request_eq same

end EsmSplit.Approaches.Operations.MachineOuter

end

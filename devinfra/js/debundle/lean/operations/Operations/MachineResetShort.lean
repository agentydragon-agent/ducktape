module

public import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.MachineResetShort

open CoreJS CoreJS.Machine

variable {w : World} {s : State w} {env : Env} {id : Nat} {kind : DeclKind}
  {x f : Name} {callee : Expr} {args : List Expr} {tail : List LinkedUnit}

/-- The third tick enters the callee expression. Even a throw at that
point only installs a raise control. The enclosing declaration cannot
finish. An unsupported operation or contract violation still escapes. -/
private theorem thirdTick :
    Machine.runUnits 3 ((id, .decl kind x (.call callee args), env) :: tail) s =
      match enter (hooks w 0) (.expr env callee) {s with region := id+1} with
      | .unknown why t => .unknown why t
      | .violated promise => .violated promise
      | _ => .fuel := by
  let k : List Frame := [.callCallee env args, .declStmt env kind x]
  have last (t : State w) :
      Machine.execStmt 3 env (.decl kind x (.call callee args)) t =
        match enter (hooks w 0) (.expr env callee) t with
        | .unknown why u => .unknown why u
        | .violated promise => .violated promise
        | _ => .fuel := by
    change (((Next.over k <$> guarded (enter (hooks w 0) (.expr env callee))) >>= Machine.run 0)
      >>= Ret.flow?) t = _
    simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases enter (hooks w 0) (.expr env callee) t <;> rfl
  simp only [Machine.runUnits, M.bind_apply, inRegion_result, last]
  cases enter (hooks w 0) (.expr env callee) {s with region := id+1} <;> rfl

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) of a live binding
suffices. Neither callability nor the contents of the tail matter. -/
theorem liveCallee {a : Addr} {v : Val} {mutable : Bool}
    (linked : env.vars.lookup f = some a) (live : s.cellAt a = some ⟨some v, mutable⟩) :
    Machine.runUnits 3 ((id, .decl kind x (.call (.var f) args), env) :: tail) s = .fuel := by
  have read : readVar env f {s with region := id+1} = .ok v {s with region := id+1} := by
    have hit : ({s with region := id+1} : State w).cellAt a = some ⟨some v, mutable⟩ := live
    simp only [readVar, linked, M.bind_apply, getState, hit]
    rfl
  rw [thirdTick]
  simp only [enter, M.bind_apply, read]
  rfl

/-- Entering a primitive callee only schedules evaluation of its operands.
In particular, resolving a global binding (even an unresolvable one) has
not yet asked the host for its value at the third tick. -/
theorem primitiveCallee {op : Prim} {inputs : List Expr} :
    Machine.runUnits 3 ((id, .decl kind x (.call (.prim op inputs) args), env) :: tail) s = .fuel := by
  rw [thirdTick]
  rfl

@[expose] def Completed : Res w Unit → Prop
  | .ok .. | .throw .. => True
  | _ => False

/-- A normal or thrown completion at any bound rules out both escaping
diagnostics at the third tick, by fuel monotonicity. -/
theorem completedCall {bound : Nat}
    (done : Completed (Machine.runUnits bound ((id, .decl kind x (.call callee args), env) :: tail) s)) :
    Machine.runUnits 3 ((id, .decl kind x (.call callee args), env) :: tail) s = .fuel := by
  let calls : List LinkedUnit := (id, .decl kind x (.call callee args), env) :: tail
  have eq : Machine.runUnits 3 calls s = .fuel ∨ Machine.runUnits 3 calls s = Machine.runUnits bound calls s := by
    rcases Nat.le_total 3 bound with le | le
    · exact Suspending.runUnits_le le calls s
    · rcases Suspending.runUnits_le le calls s with out | same
      · rw [show Machine.runUnits bound _ s = .fuel from out] at done
        exact False.elim done
      · exact Or.inr same.symm
  rcases eq with short | same
  · exact short
  rw [← same, thirdTick] at done
  rw [thirdTick]
  cases h : enter (hooks w 0) (.expr env callee) {s with region := id+1} <;> rw [h] at done <;>
    first | rfl | exact False.elim done

/-- A call initializer needs no separate three-tick replay when the
caller will supply a completion. Keep the direct check for other units. -/
def check? (bound : Nat) (s : State w) : (calls : List LinkedUnit) →
    Option (PLift (Completed (Machine.runUnits bound calls s) → Machine.runUnits 3 calls s = .fuel))
  | (_, .decl _ _ (.call ..), _) :: _ => some ⟨completedCall⟩
  | calls =>
    match Machine.runUnits 3 calls s with
    | .fuel => some ⟨fun _ => rfl⟩
    | _ => none

end EsmSplit.Approaches.Operations.MachineResetShort

end

module

public import Operations.OrderedGlobalRead

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedLocalRead

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink CoreJS.Machine
open OrderedMachine (active)

variable {w : World}

/-- The alias read and the property operation both run on the live state.
The declaration continuation writes an existing var cell or initializes a
lexical cell, using the state returned by the property operation. -/
theorem declaration {env env' : Env} {x alias : Name}
    (destCell : env.vars.lookup x = env'.vars.lookup x)
    (receiverCell : env.vars.lookup alias = env'.vars.lookup alias)
    (kind : DeclKind) (key : JSString) (n : Nat) :
    (Machine.execStmt true (n+10) env
      (.decl kind x (.get (.var alias) (.str key))) : M w Flow) =
    Machine.execStmt true (n+10) env'
      (.decl kind x (.get (.var alias) (.str key))) := by
  unfold Machine.execStmt
  apply M.bind_congr _ (fun _ => rfl)
  let dest (e : Env) := [Frame.declStmt e kind x]
  let base (e : Env) := Frame.getBase e (.str key) :: dest e
  have lookup (e : Env) :
      (Machine.run true (n+8) (.expr e (.var alias), base e) : M w Ret) =
        (Next.over (base e) <$> guarded (do give (.val (← readVar e alias))) >>= Machine.run true (n+7)) := by
    rfl
  change (Machine.run true (n+8) (.expr env (.var alias), base env) : M w Ret) =
    Machine.run true (n+8) (.expr env' (.var alias), base env')
  rw [lookup, lookup, readVar_agree receiverCell]
  apply OrderedGlobalRead.resumeRead
  · intro receiver
    apply OrderedGlobalRead.resumeRead (getProp (Machine.call true (n+4)) receiver (.str key))
      (dest env) (dest env') (n+4)
    · intro v
      simp only [dest, Machine.run, Config.stop?, Config.finished?, Config.pause?, step, resume,
        initVar_agree destCell, writeVar_agree destCell]
    · intro v; rfl
  · intro v; rfl

/-- Statement shape only. SameUnits supplies the two cell agreements. -/
def live : Stmt → Bool
  | .decl _ _ (.get (.var _) (.str _)) => true
  | _ => false

def compatible : List LinkedUnit → List LinkedUnit → Bool
  | [], [] => true
  | u :: us, v :: vs =>
    (live u.stmt || OrderedGlobalRead.compatible [u] [v]) && compatible us vs
  | _, _ => false

private theorem single {u v : LinkedUnit} (same : SameUnit u v)
    (ok : live u.stmt || OrderedGlobalRead.compatible [u] [v]) (n : Nat) :
    (Machine.runUnits true (n+10) [u] : M w Unit) = Machine.runUnits true (n+10) [v] := by
  rcases Bool.or_eq_true_iff.mp ok with read | known
  · obtain ⟨id, stmt, env⟩ := u
    obtain ⟨id', stmt', env'⟩ := v
    obtain ⟨ids, stmts, agree⟩ := same
    simp only [LinkedUnit.id, LinkedUnit.stmt, LinkedUnit.env] at ids stmts agree read
    subst id'
    subst stmt'
    unfold live at read
    split at read
    · rename_i kind x alias key
      have cell := agree.vars x (by simp [Stmt.free])
      have receiver := agree.vars alias (by simp [Stmt.free, Expr.free])
      simp only [Machine.runUnits, declaration cell receiver kind key n]
    · contradiction
  · exact OrderedGlobalRead.run_same (.cons same .nil) known n

theorem run_same {us vs : List LinkedUnit} (same : SameUnits us vs)
    (ok : compatible us vs = true) (n : Nat) :
    (Machine.runUnits true (n+10) us : M w Unit) = Machine.runUnits true (n+10) vs := by
  induction same with
  | nil => rfl
  | @cons u v us vs matched _ ih =>
    simp only [compatible, Bool.and_eq_true] at ok
    rw [OrderedGlobalRead.cons u us, OrderedGlobalRead.cons v vs, single matched ok.1, ih ok.2]

/-- Checked links supply identical initial states and ordered active units.
Equality before the drain includes the world state, abrupt outcomes and jobs. -/
theorem ordered {p q : Program} {d : Display} (proof : OrderedLinks p q)
    (l : CheckedLink p w d) (r : CheckedLink q w d)
    (ok : compatible (active l) (active r) = true) (n : Nat) :
    Machine.runProgram true w d (n+10) p = Machine.runProgram true w d (n+10) q := by
  have hit : Machine.runUnits true (n+10) (unitsOf l.linked) l.ready =
      Machine.runUnits true (n+10) (unitsOf r.linked) r.ready := by
    obtain ⟨pair, ready, root, _, same, _⟩ := proof
    rw [OrderedMachine.unique l (pair.before.forWorld w d),
        OrderedMachine.unique r (pair.after.forWorld w d)] at ok ⊢
    have units := run_same (w := w) same ok n
    simp only [CheckedLink.forWorld]
    rw [← ready, OrderedMachine.filter_inert (n+8) (unitsOf pair.before.linked) (linkState w d pair.before.ready) root,
      OrderedMachine.filter_inert (n+8) (unitsOf pair.after.linked) (linkState w d pair.before.ready) root, units]
  simp only [Machine.runProgram, M.bind_apply, l.equation, r.equation, hit]

end EsmSplit.Approaches.Operations.OrderedLocalRead

end

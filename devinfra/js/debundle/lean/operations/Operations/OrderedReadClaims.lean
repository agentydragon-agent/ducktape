module

public import Operations.MachineScopeCheck
public import Operations.OrderedGlobalRead

@[expose] public section

namespace EsmSplit.Approaches.Operations.OrderedGlobalRead

open CoreJS CoreJS.Machine

variable {w : World}

-- These three claims assume only matching binding cells. Unlike Agree,
-- they allow different receivers and home objects in the two environments.
theorem variableDeclaration {env env' : Env} {x source : Name}
    (destCell : env.vars.lookup x = env'.vars.lookup x)
    (sourceCell : env.vars.lookup source = env'.vars.lookup source)
    (kind : DeclKind) (n : Nat) :
    (Machine.execStmt true (n+8) env (.decl kind x (.var source)) : M w Flow) =
      Machine.execStmt true (n+8) env' (.decl kind x (.var source)) :=
  initializeDecl destCell kind (n+6) (Immediate.eval (.named sourceCell))

/-- GetValue (#sec-getvalue) for literal keys. Pass the actual base as
receiver (GetThisValue, #sec-getthisvalue) in the state left by lookup.
An abrupt lookup skips the key and property access. -/
private theorem Returns.getBase {e e' : Env} {k l : List Frame}
    (ret : Returns w k l) (key : JSString) :
    Returns w (.getBase e (.str key) :: k) (.getBase e' (.str key) :: l) := by
  constructor
  · intro n receiver
    have get := MachineScope.effect ret (.getKey receiver)
      (fun m v => getProp (Machine.call true m) receiver v)
      (fun _ _ _ => rfl) (fun _ _ _ => rfl)
    match n with
    | 0 | 1 => rfl
    | m+2 => exact get.value m (.str key)
  · intro n v
    cases n with
    | zero => rfl
    | succ n => exact ret.raised n v

theorem declaration {env env' : Env} {x : Name} (same : env.vars.lookup x = env'.vars.lookup x)
    (kind : DeclKind) (binding : String) (key : JSString) (n : Nat) :
    (Machine.execStmt true (n+8) env
      (.decl kind x (.get (.prim (.globalRef binding) []) (.str key))) : M w Flow) =
    Machine.execStmt true (n+8) env'
      (.decl kind x (.get (.prim (.globalRef binding) []) (.str key))) := by
  apply initializeDecl same kind (n+6)
  intro ret fuel
  have next := ret.getBase (e := env) (e' := env') key
  match fuel with
  | 0 | 1 | 2 | 3 => rfl
  | m+4 =>
    exact resumeRead (prim (Machine.call true m) (.globalRef binding) [])
      _ _ m (next.value m) (next.raised m)

theorem aliasDeclaration {env env' : Env} {x alias : Name}
    (destCell : env.vars.lookup x = env'.vars.lookup x)
    (receiverCell : env.vars.lookup alias = env'.vars.lookup alias)
    (kind : DeclKind) (key : JSString) (n : Nat) :
    (Machine.execStmt true (n+8) env
      (.decl kind x (.get (.var alias) (.str key))) : M w Flow) =
    Machine.execStmt true (n+8) env'
      (.decl kind x (.get (.var alias) (.str key))) := by
  apply initializeDecl destCell kind (n+6)
  intro ret fuel
  cases fuel with
  | zero => rfl
  | succ m => exact Immediate.eval (.named receiverCell) (ret.getBase key) m

/-- Regression domain for the original ordered reads. Production dispatch
uses MachineScope.supported, which also admits nested initializers. -/
def live : Stmt → Bool
  | .decl _ _ (.var _) => true
  | .decl _ _ (.func _) => true
  | .decl _ _ (.get (.prim (.globalRef _) []) (.str _)) => true
  | .decl _ _ (.get (.var _) (.str _)) => true
  | _ => false

theorem live_two {env env' : Env} {stmt : Stmt}
    (agree : Agree stmt.free env env') (ok : live stmt = true) (n : Nat) :
    (Machine.execStmt true (n+2) env stmt : M w Flow) = Machine.execStmt true (n+2) env' stmt := by
  apply MachineScope.statement agree _ n
  unfold live at ok
  split at ok <;> first | rfl | contradiction

theorem live_same {env env' : Env} {stmt : Stmt}
    (agree : Agree stmt.free env env') (ok : live stmt = true) (n : Nat) :
    (Machine.execStmt true (n+8) env stmt : M w Flow) = Machine.execStmt true (n+8) env' stmt :=
  live_two agree ok (n+6)

end EsmSplit.Approaches.Operations.OrderedGlobalRead

end

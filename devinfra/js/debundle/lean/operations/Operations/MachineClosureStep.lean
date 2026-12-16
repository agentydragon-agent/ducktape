module

public import Operations.MachineDeclaration
import EsmSplit.CoreJS.LinkWorld

public section

namespace EsmSplit.Approaches.Operations.MachineClosureStep

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

/-- [OrdinaryFunctionCreate](https://tc39.es/ecma262/#sec-ordinaryfunctioncreate)
saves the captured environment without running the body. The machine consumes
one tick even when creation allocates a self binding and a prototype. -/
theorem expression {w : World} {s t : State w} {env : Env} {f : Func} {v : Val}
    (made : makeFunc env f f.display s = .ok v t) (k : List Frame) (n : Nat) :
    Machine.run (n+1) (.expr env (.func f), k) s = Machine.run n (.ret (.val v), k) t := by
  change ((Next.over k <$> guarded (do give (.val (← makeFunc env f)))) >>= Machine.run n) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, made]
  rfl

/-- A function expression captures its environment without executing the body.
Its display name comes from the expression, including in a data property. -/
def initializer? (s : State World.probe) (env : Env) (f : Func) :
    Option (MachineDeclaration.Initializer s env (.func f)) :=
  match made : makeFunc env f f.display s with
  | .ok v t => some ⟨1, v, t, fun w d => expression (makeFunc_from_probe made w d)⟩
  | _ => none

def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.func f), env) =>
    MachineDeclaration.fromInitializer? s id env kind x (.func f) fun active => initializer? active env f
  | _ => none

end EsmSplit.Approaches.Operations.MachineClosureStep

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

/-- A function-expression declaration uses the exact allocation and captured
addresses from makeFunc. Its body need not belong to the prefix fragment. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.func f), env) =>
    match made : makeFunc env f f.display {s with region := id+1} with
    | .ok v t => MachineDeclaration.budget? s id env kind x (.func f) 1 v t fun w d =>
        expression (makeFunc_from_probe made w d)
    | _ => none
  | _ => none

def prefixStep? (s : State World.probe) (n : Nat) (u : LinkedUnit) :
    Option {next // SharedPrefix.Step s n u.id u.env u.stmt next} :=
  (check? s u).bind (·.prefixStep? n)

end EsmSplit.Approaches.Operations.MachineClosureStep

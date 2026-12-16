module

public import Operations.MachineDeclaration

public section

namespace EsmSplit.Approaches.Operations.MachineRegExpLiteral

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior

/-- [Regular Expression Literals: Evaluation](https://tc39.es/ecma262/#sec-regular-expression-literals-runtime-semantics-evaluation)
uses [RegExpCreate](https://tc39.es/ecma262/#sec-regexpcreate). CoreJS
represents the already parsed pattern and flags as RegExpData. The machine
allocates a fresh object in one step, without resolving a constructor. -/
theorem expression {w : World} {s t : State w} {env : Env} {data : RegExpData} {a : Addr}
    (made : alloc (regexpObject data) s = .ok a t) (k : List Frame) (n : Nat) :
    Machine.run (n+1) (.expr env (.regexp data), k) s = Machine.run n (.ret (.val (.obj a)), k) t := by
  change ((Next.over k <$> guarded (do give (.val (.obj (← alloc (regexpObject data)))))) >>=
    Machine.run n) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, made]
  rfl

private theorem allocLinked {s t : State World.probe} {o : Obj} {a : Addr}
    (made : alloc o s = .ok a t) (w : World) (d : Display) :
    alloc o (linkState w d s) = .ok a (linkState w d t) := by
  simp only [alloc, linkState] at made ⊢
  split at made <;> cases made <;> simp_all

/-- Only direct literal initializers. Support for a later match or other
operation on this object must be established at the point of use. -/
def check? (s : State World.probe) : (u : LinkedUnit) → Option (MachineDeclaration.Budget s u)
  | (id, .decl kind x (.regexp data), env) =>
    match made : alloc (regexpObject data) {s with region := id+1} with
    | .ok a t => MachineDeclaration.budget? s id env kind x (.regexp data) 1 (.obj a) t fun w d =>
        expression (allocLinked made w d)
    | _ => none
  | _ => none

end EsmSplit.Approaches.Operations.MachineRegExpLiteral

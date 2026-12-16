module

public import Operations.MachineExchange
import Operations.MachineWritable

public section

namespace EsmSplit.Approaches.Operations.MachineWritableSwap

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineExchange

/-- Only the binding table is fixed before the prefix. The reached
state includes the actual heap, jobs and world after a successful run. -/
private def Reached (ready : State World.probe) (pre : List LinkedUnit) (w : World) (s : State w) : Prop :=
  ∃ (start : State w) (n : Nat), start.cells = ready.cells ∧ Machine.runUnits n pre start = .ok () s

private def lookup (ready : State World.probe) (pre : List LinkedUnit) : Lookup (Reached ready pre) :=
  fun c => do
    match live : ready.cellAt c with
    | some ⟨old, mutable⟩ =>
      let ⟨next, keep⟩ ← MachineWritable.check c pre (.bound old.isSome mutable)
      return ⟨next, by
        rintro w s ⟨start, n, cells, ran⟩
        refine keep ran ⟨old, ?_, id⟩
        simp only [State.cellAt, cells]
        exact live⟩
    | none => none

/-- Alias sources must be readable and var destinations writable when
the adjacent declarations are reached. -/
def checkAt? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit)
    (tail : List LinkedUnit) :
    Option (PLift (∀ (w : World) (s : State w) n, s.cells = ready.cells →
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) s =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) s)) := do
  let ⟨same⟩ ← atomSwap? (lookup ready pre) pre a b tail
  return ⟨fun w s n cells => same w n s fun _ ran => ⟨s, n+2, cells, ran⟩⟩

/-- The actual value read from the prefix need not be predictable.
Only the peer's region can change before the second declaration runs. -/
private def available? (ready : State World.probe) (pre : List LinkedUnit) (u : LinkedUnit) (peer : Nat) :
    Option (PLift (∀ {w : World} {s t : State w} {n : Nat},
      s.cells = ready.cells → Machine.runUnits n pre s = .ok () t → MachineUniform.Available u peer t)) := do
  if let some ⟨safe⟩ := MachineUniform.safe? u then
    return ⟨fun _ _ m v _ size => safe _ m v size⟩
  match hit : u with
  | (id, .decl kind x (.arr es), env) =>
    if lexical : kind ≠ .var then
      let some dest := (env.vars.lookup x).attach | none
      let ⟨reads⟩ ← MachineExchange.arrayReads? (lookup ready pre) peer env es
      return ⟨by
        subst u
        intro w s t n cells ran m v agree size
        obtain ⟨vs, args⟩ := reads (s := t) ⟨s, n, cells, ran⟩ {v with region := id+1} agree
        exact MachineUniform.safeDeclaration lexical dest.property (.elements args) m size⟩
    else none
  | _ =>
    let write ← MachineExchange.write? (lookup ready pre) u
    if away : ∀ c ∈ write.cell :: write.reads, c.region ≠ peer+1 then
      return ⟨by
        intro w s t n cells ran m v agree _
        have reached : Reached ready pre w t := ⟨s, n, cells, ran⟩
        unfold MachineUniform.action
        rw [write.run reached m v (fun c mem => agree c (away c mem))]
        split
        · exact .inl rfl
        · exact .inr ⟨_, rfl⟩⟩
    else none

def check? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit)
    (tail : List LinkedUnit) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  if let some ⟨same⟩ := checkAt? ready pre a b tail then
    return ⟨fun w d n => same w (linkState w d ready) n rfl⟩
  MachineUniform.step? ready pre a b tail (available? ready pre)

/-- Recheck binding evidence after each change to the current prefix. -/
def schedule? (ready : State World.probe) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let run := fun (units : List LinkedUnit) (w : World) (d : Display) (n : Nat) =>
    Machine.runUnits (n+2) units (linkState w d ready)
  let ⟨same⟩ ← MachineExchange.replay run
    (fun h => funext fun w => funext fun d => funext fun n => congrFun (h w n) (linkState w d ready))
    us vs (fun pre a b tail => do
      let ⟨step⟩ ← check? ready pre a b tail
      return ⟨funext fun w => funext fun d => funext (step w d)⟩) (← plan)
  return ⟨fun w d n => congrFun (congrFun (congrFun same w) d) n⟩

end EsmSplit.Approaches.Operations.MachineWritableSwap

end

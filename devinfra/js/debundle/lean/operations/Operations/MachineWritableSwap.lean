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

/-- The same successful-prefix evidence, restricted to the admitted worlds.
Each declaration can independently use either a binding or a stable read. -/
def checkIn? (ps : List HostPromise) (ready : State World.probe) (pre : List LinkedUnit)
    (a b : LinkedUnit) (tail : List LinkedUnit) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d n,
      Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  if let some ⟨same⟩ := check? ready pre a b tail then
    return ⟨fun w _ => same w⟩
  guard (!ps.isEmpty)
  let P := fun w s => HostPromise.Worlds ps w ∧ Reached ready pre w s
  let live : Lookup P := fun c => do
    let ⟨mutable, ok⟩ ← lookup ready pre c
    return ⟨mutable, fun h => ok h.2⟩
  let operand (u : LinkedUnit) : Option ((cost : Nat) × Write P u cost) :=
    (write? live u).map (fun x => ⟨1, x⟩) <|>
    (memberWrite? ps (fun h => h.1) live u).map (fun x => ⟨7, x⟩)
  let ⟨_, x⟩ ← operand a
  let ⟨_, y⟩ ← operand b
  let ⟨same⟩ ← writeSwap? pre x y tail
  return ⟨fun w hw d n => same w n (linkState w d ready) fun _ ran =>
    ⟨hw, linkState w d ready, n+2, rfl, ran⟩⟩

/-- Recheck binding evidence after each change to the current prefix. -/
def scheduleIn? (ps : List HostPromise) (ready : State World.probe) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (∀ w, HostPromise.Worlds ps w → ∀ d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let run := fun (units : List LinkedUnit) (w : World) (_ : HostPromise.Worlds ps w) (d : Display) (n : Nat) =>
    Machine.runUnits (n+2) units (linkState w d ready)
  let ⟨same⟩ ← MachineExchange.replay run
    (fun h => funext fun w => funext fun _ => funext fun d => funext fun n => congrFun (h w n) (linkState w d ready))
    us vs (fun pre a b tail => do
      let ⟨step⟩ ← checkIn? ps ready pre a b tail
      return ⟨funext fun w => funext fun hw => funext fun d => funext (step w hw d)⟩) (← plan)
  return ⟨fun w hw d n => congrFun (congrFun (congrFun (congrFun same w) hw) d) n⟩

def schedule? (ready : State World.probe) (us vs : List LinkedUnit)
    (plan : Option (List Nat) := ExchangeScript.scriptFor us vs) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let ⟨same⟩ ← scheduleIn? [] ready us vs plan
  return ⟨fun w => same w (by simp [HostPromise.Worlds])⟩

end EsmSplit.Approaches.Operations.MachineWritableSwap

end

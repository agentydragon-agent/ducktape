module

public import Operations.MachineExchange
import Operations.MachineWritable

public section

namespace EsmSplit.Approaches.Operations.MachineWritableSwap

open CoreJS CoreJS.Machine CoreJS.LinkedBehavior MachineExchange

/-- A prefix is run in any world and presentation. Writability is needed
only if it finishes successfully. -/
private def Reached (ready : State World.probe) (pre : List LinkedUnit) (w : World) (s : State w) : Prop :=
  ∃ d n, Machine.runUnits n pre (linkState w d ready) = .ok () s

private def writable? (ready : State World.probe) (pre : List LinkedUnit) (c : Addr) :
    Option (PLift (WritableUnder (Reached ready pre) c)) := do
  match live : ready.cellAt c with
  | some ⟨some old, true⟩ =>
    let ⟨keep⟩ ← MachineWritable.check c pre
    return ⟨by
      rintro w s ⟨d, n, ran⟩
      exact keep (old := old) ran live⟩
  | _ => none

/-- Hoisted bindings must remain writable through the prefix; lexical
initialization needs no such evidence. -/
def check? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit)
    (tail : List LinkedUnit) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) (pre ++ a :: b :: tail) (linkState w d ready) =
      Machine.runUnits (n+2) (pre ++ b :: a :: tail) (linkState w d ready))) := do
  let ⟨same⟩ ← literalSwap? (writable? ready pre) pre a b tail
  return ⟨fun w d n => same w n (linkState w d ready) fun _ ran => ⟨d, n+2, ran⟩⟩

/-- Replay the saved plan once. Lexical writes are unconditional; a
hoisted target must still be writable after each current prefix. -/
def schedule? (ready : State World.probe) (us vs : List LinkedUnit) (plan : Option (List Nat)) :
    Option (PLift (∀ w d n, Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let run := fun (units : List LinkedUnit) (w : World) (d : Display) (n : Nat) =>
    Machine.runUnits (n+2) units (linkState w d ready)
  let ⟨same⟩ ← MachineExchange.replay run
    (fun h => funext fun w => funext fun d => funext fun n => congrFun (h w n) (linkState w d ready))
    us vs (fun pre a b tail _ => do
      let ⟨step⟩ ← check? ready pre a b tail
      return ⟨funext fun w => funext fun d => funext (step w d)⟩) (← plan)
  return ⟨fun w d n => congrFun (congrFun (congrFun same w) d) n⟩

end EsmSplit.Approaches.Operations.MachineWritableSwap

end

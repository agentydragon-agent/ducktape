module

public import Operations.StableProjectionAudit
public import Operations.ReachedCallEffects

public section

namespace EsmSplit.Approaches.Operations.AdmittedCaptureCut

open CoreJS CoreJS.LinkedBehavior MachineIntrinsicBudget ScheduleFrontier ReachedCallEffects

/-- A declaration reads its projected inputs and writes its linked destination.
Including the destination as a read conservatively covers a var's access check. -/
def footprint (c : Capture ps s env x e kind) : Effect :=
  effect (c.dest :: c.source.cells) [c.dest]

/-- Supply the local pair law from a validated crossing at this reached state.
The descriptor and both access checks belong to the same effective promises
and store. Both interpreters retain their original fuel. -/
theorem pair {s : State World.probe} (a : Capture ps s env x e kind)
    (b : Capture ps s scope y rhs peerKind) (i j : Nat)
    (ind : Independent (footprint a) (footprint b))
    (w : World) (hw : HostPromise.Worlds ps w) (d : Display) (n : Nat) :
    let u : LinkedUnit := (i, .decl kind x e, env)
    let v : LinkedUnit := (j, .decl peerKind y rhs, scope)
    let t := linkState w d s
    runUnits n [u,v] t = runUnits n [v,u] t ∧
      Machine.runUnits n [u,v] t = Machine.runUnits n [v,u] t := by
  obtain ⟨reads,writes⟩ := apart ind
  have safe : MachineCapture.First ps s (i, .decl kind x e, env) (j, .decl peerKind y rhs, scope) :=
    .read a b (fun eq => (writes _ List.mem_cons_self).2 (eq ▸ List.mem_cons_self))
      (fun h => (writes _ List.mem_cons_self).1 (List.mem_cons_of_mem _ h))
      (fun h => reads _ (List.mem_cons_of_mem _ h) List.mem_cons_self)
  exact ⟨StableRead.firstRuns safe w hw d n, safe.machine w hw d n⟩

end EsmSplit.Approaches.Operations.AdmittedCaptureCut

end

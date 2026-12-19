module

public import Operations.MachineExchange
public import Operations.MachineScopeCheck
public import EsmSplit.CoreJS.LinkedPivotStructure
public import EsmSplit.CoreJS.MachineCallIsolation

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachinePrivateReset

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine

/-- The free bindings and allocation region must both be outside the private
row. Scope agreement lets the machine run in its actual linked environment. -/
def safe (r : Nat) (u : LinkedUnit) : Bool :=
  u.id + 1 != r && (u.env.capture u.stmt.free).nodes.all (outsideRegion r) &&
    MachineScope.supported u.stmt

private theorem returned {w : World} {cell : Addr} {u : LinkedUnit} {s t : State w} {f : Flow}
    (nz : cell.region ≠ 0) (closed : Access [] (Outside cell.region) s)
    (ok : safe cell.region u) (n : Nat)
    (run : inRegion u.id (Machine.execStmt (n+2) u.env u.stmt) s = .ok f t) :
    Access [] (Outside cell.region) t ∧ t.cellAt cell = s.cellAt cell ∧ t.region = 0 := by
  simp only [safe, Bool.and_eq_true, bne_iff_ne, List.all_eq_true] at ok
  let e := u.env.capture u.stmt.free
  have scope := MachineScope.statement (w := w) (Agree.capture u.env u.stmt.free) ok.2 n
  have env : Env.Safe (Outside cell.region) e := fun node mem =>
    (outsideRegion_iff _ _).mp (ok.1.2 node mem)
  have frame := ((outsideRowFrames w nz (n+2)).execute [] (by simp)
    (.stmt e u.stmt, []) ⟨env, savedRoots_nil⟩).bind fun _ h => h.flow_frame
  change ReachFrame _ _ _ _ _ _ (Machine.execStmt (n+2) e u.stmt : M w Flow) at frame
  unfold e at frame
  rw [scope] at frame
  obtain ⟨v, ran, rfl⟩ := inRegion_ok_state run
  have access := closed.withRegion (u.id+1)
  have active : Runs (fun _ => True) cell.region (u.id+1) := ⟨ok.1.1, trivial⟩
  have graph := frame.accessible _ access active
  have keep := ((frame.framesAt _ access active).replayAssign cell .undef).2
  rw [ran] at graph keep
  exact ⟨graph.2.withRegion 0, keep, rfl⟩

/-- Only normal returns reach the next row or a delayed reset. This
induction carries the complete private binding and the reachable roots. -/
theorem reached {w : World} {cell : Addr} {s t : State w} (us : List LinkedUnit)
    (nz : cell.region ≠ 0) (ready : MachineExchange.ResetAt cell s)
    (access : Access [] (Outside cell.region) s) (ok : us.all (safe cell.region)) (n : Nat)
    (hit : Machine.runUnits (n+2) us s = .ok () t) :
    MachineExchange.ResetAt cell t ∧ Access [] (Outside cell.region) t := by
  induction us generalizing s with
  | nil => cases hit; exact ⟨ready, access⟩
  | cons u us ih =>
    obtain ⟨id, stmt, env⟩ := u
    simp only [List.all_cons, Bool.and_eq_true] at ok
    obtain ⟨f, v, head, tail⟩ := bind_ok hit
    obtain ⟨next, kept, root⟩ := returned (u := (id, stmt, env)) nz access ok.1 n head
    exact ih ⟨root, kept.trans ready.2⟩ next ok.2 tail

/-- A completed common literal declaration has already spent the four
ticks required by the reset. Shorter runs never reach the exchange. -/
def enough? (pre : List LinkedUnit) : Option (PLift (∀ (w : World) n (s t : State w),
    Machine.runUnits (n+2) pre s = .ok () t → 4 ≤ n+2)) := do
  match shape : pre with
  | [] => none
  | u :: tail => do
    let write ← MachineExchange.write? u
    return ⟨by
      intro w n s t hit
      rw [shape] at hit
      by_cases short : n < 2
      case neg => omega
      have eq := write.budget w n s
      rw [ite_eq_left short] at eq
      obtain ⟨id, stmt, env⟩ := u
      change inRegion id (Machine.execStmt (n+2) env stmt) s = .fuel at eq
      simp only [Machine.runUnits, M.bind_apply, eq] at hit
      cases hit⟩

/-- A per-crossing producer for a fixed script. It does not run the
prefix in a sample host, execute the call, or select a different order. -/
def pair? (ready : State World.probe) (pre : List LinkedUnit) (a b : LinkedUnit) :
    Option (PLift (∀ w d n mid,
      Machine.runUnits (n+2) pre (linkState w d ready) = .ok () mid →
      Machine.runUnits (n+2) [a,b] mid = Machine.runUnits (n+2) [b,a] mid)) := do
  match shape : a with
  | (id, .decl .var x .undef, env) =>
    let ⟨cell, bound⟩ ← (env.vars.lookup x).attach
    let ⟨enough⟩ ← enough? pre
    if h : cell.region ≠ 0 ∧ MachineExchange.ResetAt cell ready ∧
        accessOk ready [] (outsideRegion cell.region) ∧ pre.all (safe cell.region) ∧ safe cell.region b then
      return ⟨by
        intro w d n mid hit
        obtain ⟨atReset, closed⟩ := reached pre h.1 (s := linkState w d ready) ⟨h.2.1.1, h.2.1.2⟩
          (accessOk_outsideRegion (s := linkState w d ready) h.2.2.1) h.2.2.2.1 n hit
        rw [shape]
        apply MachineExchange.commuteReset id (n+2) [b] bound atReset
        · intro low
          exact (Nat.not_lt.mpr (enough w n _ _ hit) low).elim
        · intro t normal
          exact (reached [b] h.1 atReset closed (by simpa using h.2.2.2.2) n normal).1⟩
    else none
  | _ => none

/-- Replay the supplied script on the linked initial state. The existing
replayer checks the prefix positions and the scopes of the final schedule. -/
def check? (ready : State World.probe) (us vs : List LinkedUnit) (script : List Nat) :
    Option (PLift (∀ w d n,
      Machine.runUnits (n+2) us (linkState w d ready) =
      Machine.runUnits (n+2) vs (linkState w d ready))) := do
  let run := fun (rows : List LinkedUnit) (w : World) d n =>
    Machine.runUnits (n+2) rows (linkState w d ready)
  let project {l r : List LinkedUnit} (h : MachineExchange.EqualRuns l r) : run l = run r := by
    funext w d n
    exact congrFun (h w n) _
  let ⟨same⟩ ← MachineExchange.replay run project (fun pre a b tail => do
      if let some ⟨all⟩ := MachineExchange.literalStep? pre a b tail then return ⟨project all⟩
      let ⟨swap⟩ ← pair? ready pre a b
      return ⟨by
        funext w d n
        apply MachineExchange.afterPrefix
        intro mid hit
        change Machine.runUnits (n+2) ([a,b] ++ tail) mid = Machine.runUnits (n+2) ([b,a] ++ tail) mid
        rw [MachineExchange.append, MachineExchange.append (n+2) [b,a], M.bind_apply, M.bind_apply,
          swap w d n mid hit]⟩) us vs script
  return ⟨fun w d n => congrFun (congrFun (congrFun same w) d) n⟩

end EsmSplit.Approaches.Operations.MachinePrivateReset

end

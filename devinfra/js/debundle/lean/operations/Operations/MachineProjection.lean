module

public import Operations.MachineRead
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.HostPromise

public section

namespace EsmSplit.Approaches.Operations.MachineProjection

open CoreJS CoreJS.Machine

variable {w : World} {s : State w} {env : Env} {a : Expr} {v : Val} {i : Nat}

theorem Reads.intrinsic {d : StableIntrinsic} (hw : d.Satisfied w) (direct : d.DirectRead) :
    Reads s env d.readExpr 7 d.property.value.val := by
  obtain ⟨route, owner, value⟩ := direct
  refine Reads.member (i := 3) (x := .host d.binding.identity.handle) ?_ ?_
  · exact Reads.globalRef (congrFun (hw.1.readObservedRef_eq_pure owner) s)
  · intro n
    exact congrFun (StableIntrinsic.member_ok hw route value) s

theorem Reads.declaration (h : Reads s env a i v) (kind : DeclKind) (name : Name) (n : Nat) :
    Machine.execStmt true (n + 3 + i + 1) env (.decl kind name a) s =
      ((if kind == .var then writeVar env name v else initVar env name v) >>= fun _ => pure .normal) s := by
  change (Machine.run true (n + 3 + i) (.expr env a, [.declStmt env kind name]) >>= Ret.flow?) s = _
  rw [M.bind_apply, h, ← M.bind_apply]
  exact congrFun (SharedPrefix.finish env kind name v n) s

/-- Only selected promises already discharged for this world are usable. -/
structure Contract (w : World) where
  constructorRead : Option (PLift (w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp)))
  entries : List StableIntrinsic
  holds : StableIntrinsic.Worlds entries w

def Contract.empty : Contract w := ⟨none, [], by simp [StableIntrinsic.Worlds]⟩

def Contract.admitted {ps : List HostPromise} (hw : HostPromise.Worlds ps w) : Contract w :=
  let constructorRead := ps.attach.findSome? fun
    | ⟨.observations _ obs, mem⟩ => do
      let ⟨read⟩ ← HostPromise.readEvidence obs (.binding "RegExp") (.identity IntrinsicName.regExp)
      return PLift.up (read w (hw _ mem))
    | _ => none
  ⟨constructorRead, HostPromise.intrinsics ps, HostPromise.intrinsics_worlds hw⟩

private def host (contract : Contract w) (s : State w) (env : Env) (e : Expr) :
    Option (Projection s env e) :=
  contract.entries.attach.findSome? fun ⟨d, mem⟩ => do
    let ⟨same⟩ ← d.readMatch e
    let ⟨direct⟩ ← d.directRead?
    return ⟨[], d.property.value.val, 7, by
      intro t _ _
      rw [same]
      exact Reads.intrinsic (contract.holds d mem) direct⟩

def project (contract : Contract w) (s : State w) (env : Env) : (e : Expr) → Option (Projection s env e)
  | .get (.prim (.globalRef name) []) (.str key) =>
    host contract s env (.get (.prim (.globalRef name) []) (.str key))
  | .get (.var name) key => projectPath s env (.get (.var name) key)
  | .binary op left right => do
    let a ← atom s env left
    let b ← atom s env right
    if plain : objectAddition op a.value b.value = false then
      match hit : binop op a.value b.value w.hostObject with
      | .ok value =>
        return ⟨a.cells ++ b.cells, value, 1 + b.cost + 1 + a.cost + 1, by
          intro t agree heap
          exact Reads.binary (a.replay t (agree.mono fun _ h => List.mem_append_left _ h) heap)
            (b.replay t (agree.mono fun _ h => List.mem_append_right _ h) heap) fun n => by
              simp only [applyBinary, plain, Bool.false_eq_true, ↓reduceIte, hit]
              rfl⟩
      | .error _ => none
    else none
  | _ => none

end EsmSplit.Approaches.Operations.MachineProjection

end

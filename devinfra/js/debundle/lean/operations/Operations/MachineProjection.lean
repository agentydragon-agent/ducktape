module

public import Operations.MachineRead
public import Operations.SharedPrefix
public import EsmSplit.CoreJS.Fragment
public import EsmSplit.CoreJS.HostPromise
public import EsmSplit.CoreJS.StableIntrinsicRead

public section

namespace EsmSplit.Approaches.Operations.MachineProjection

open CoreJS CoreJS.Machine

variable {w : World} {s : State w} {env : Env} {a : Expr} {v : Val} {i : Nat}

theorem Reads.intrinsic {d : StableIntrinsic} (hw : d.Satisfied w) (direct : d.DirectRead) :
    Reads s env d.readExpr 7 d.property.value.val := by
  obtain ⟨route, owner, value⟩ := direct
  refine Reads.member (i := 3) (x := .host d.binding.identity.handle) ?_ (Reads.literal rfl) ?_
  · exact Reads.globalRef (congrFun (hw.1.readObservedRef_eq_pure owner) s)
  · intro n
    exact congrFun (StableIntrinsic.member_ok hw route value) s

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) for a directly observed
intrinsic member. The descriptor supplies the receiver and key, and the
selected observations justify the result in any reached state. -/
def stableMember? (ps : List HostPromise) (e : Expr) :
    Option {value : HostValue // ∀ {world : World}, HostPromise.Worlds ps world →
      ∀ (t : State world) (env : Env), Reads t env e 7 value.val} :=
  (HostPromise.intrinsics ps).attach.findSome? fun ⟨desc, mem⟩ => do
    let ⟨same⟩ ← desc.readMatch e
    let ⟨direct⟩ ← desc.directRead?
    return ⟨desc.property.value, by
      intro world hw t env
      rw [same]
      exact Reads.intrinsic (HostPromise.intrinsics_worlds hw desc mem) direct⟩

theorem Reads.declaration (h : Reads s env a i v) (kind : DeclKind) (name : Name) (n : Nat) :
    Machine.execStmt (n + 3 + i + 1) env (.decl kind name a) s =
      ((if kind == .var then writeVar env name v else initVar env name v) >>= fun _ => pure .normal) s := by
  change (Machine.run (n + 3 + i) (.expr env a, [.declStmt env kind name]) >>= Ret.flow?) s = _
  rw [M.bind_apply, h, ← M.bind_apply]
  exact congrFun (SharedPrefix.finish env kind name v n) s

/-- Only selected promises already discharged for this world are usable. -/
structure Contract (w : World) where
  constructorRead : Option (PLift (w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp)))
  entries : List StableIntrinsic
  holds : StableIntrinsic.Worlds entries w

def Contract.empty : Contract w := ⟨none, [], by simp [StableIntrinsic.Worlds]⟩

/-- Use the same observation for all-fuel placement and reached-state replay. -/
def constructorRead? (ps : List HostPromise) :
    Option (PLift (∀ w, HostPromise.Worlds ps w →
      w.StableRead (.binding "RegExp") (.identity IntrinsicName.regExp))) :=
  ps.attach.findSome? fun
    | ⟨.observations _ obs, mem⟩ => do
      let ⟨read⟩ ← HostPromise.readEvidence obs (.binding "RegExp") (.identity IntrinsicName.regExp)
      return ⟨fun w hw => read w (hw _ mem)⟩
    | _ => none

def Contract.admitted {ps : List HostPromise} (hw : HostPromise.Worlds ps w) : Contract w :=
  ⟨(constructorRead? ps).map (fun r => ⟨r.down w hw⟩), HostPromise.intrinsics ps, HostPromise.intrinsics_worlds hw⟩

private def binary? {left right : Expr} (op : BinOp) (a : Projection s env left) (b : Projection s env right) :
    Option (Projection s env (.binary op left right)) := do
  if plain : objectAddition op a.value b.value = false then
    match hit : binop op a.value b.value w.hostObject with
    | .ok value =>
      return ⟨a.cells ++ b.cells, value, 1 + b.cost + 1 + a.cost + 1, by
        intro t agree heap
        exact Reads.directBinary (a.replay t (agree.mono fun _ h => List.mem_append_left _ h) heap)
          (b.replay t (agree.mono fun _ h => List.mem_append_right _ h) heap) plain hit⟩
    | .error _ => none
  else none

/-- Closed scalar syntax uses the same exact transitions as reached reads.
The unary subset excludes the typeof identifier path and coercion hooks. -/
def scalar? (s : State w) (env : Env) : (e : Expr) → Option (Projection s env e)
  | .seq left right => do
    let first ← scalar? s env left
    let second ← scalar? s env right
    return ⟨first.cells ++ second.cells, second.value, first.cost + second.cost + 2, fun t agree heap =>
      Reads.sequence (first.replay t (agree.mono fun _ h => List.mem_append_left _ h) heap)
        (second.replay t (agree.mono fun _ h => List.mem_append_right _ h) heap)⟩
  | .unary op a => do
    let x ← scalar? s env a
    let ⟨v, step⟩ ← unary? s op x.value
    return ⟨x.cells, v, x.cost + 2, fun t agree heap => step (x.replay t agree heap)⟩
  | .binary op a b => do
    guard (Expr.binary op a b).literalArithmetic
    binary? op (← scalar? s env a) (← scalar? s env b)
  | .var _ => none
  | e => atom s env e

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
    binary? op a b
  | _ => none

end EsmSplit.Approaches.Operations.MachineProjection

end

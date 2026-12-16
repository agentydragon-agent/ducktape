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

/-- ApplyStringOrNumericBinaryOperator (#sec-applystringornumericbinaryoperator)
after both operands have completed. Object addition could invoke user code. -/
private def binary? {left right : Expr} (op : BinOp) (a : Projection s env left) (b : Projection s env right) :
    Option (Projection s env (.binary op left right)) := do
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

/-- Closed scalar syntax uses the same exact transitions as reached reads.
The unary subset excludes the typeof identifier path and coercion hooks. -/
def scalar? (s : State w) (env : Env) : (e : Expr) → Option (Projection s env e)
  | .unary op a => do
    if safe : localUnaryOperand op a then
      let x ← scalar? s env a
      match ok : unop s op x.value with
      | .ok value =>
        return ⟨x.cells, value, x.cost + 2, by
          intro t agree heap k n
          rw [show n + (x.cost + 2) = n+1+x.cost+1 by omega]
          have enter : Machine.run true (n+1+x.cost+1) (.expr env (.unary op a), k) t =
              Machine.run true (n+1+x.cost) (.expr env a, .unaryOperand op :: k) t := by
            rcases localUnaryOperand_ops safe with rfl | rfl | rfl <;> rfl
          rw [enter, x.replay t agree heap]
          have result : unop t op x.value = .ok value := by
            rcases localUnaryOperand_ops safe with rfl | rfl | rfl <;> exact ok
          change ((Next.over k <$> guarded (do give (.val (← lift (unop (← getState) op x.value))))) >>=
            Machine.run true n) t = _
          simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, getState, result]
          rfl⟩
      | _ => none
    else none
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

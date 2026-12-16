module

public import Operations.MachineScope

@[expose] public section

namespace EsmSplit.Approaches.Operations.MachineScope

open CoreJS CoreJS.Machine
open OrderedGlobalRead (Returns)

variable {w : World} {e e' : Env} {k l : List Frame} {base key rhs : Expr}

/-- [PutValue](https://tc39.es/ecma262/#sec-putvalue) uses the saved
Reference Record. Return the assigned value even if a setter returns
another value. A throw unwinds with the post-write state. -/
private theorem put {ref : Ref} (same : Agree ref.names e e') (ret : Returns w k l)
    (frame : Env → Frame) (compute : Nat → Val → M w Val)
    (value : ∀ env stack n v,
      (Machine.run true (n+1) (.ret (.val v), frame env :: stack) : M w Ret) =
        (Next.over stack <$> guarded (do
          let result ← compute n v
          putRef (Machine.call true n) env ref result
          give (.val result)) >>= Machine.run true n))
    (raised : ∀ env stack n err,
      (Machine.run true (n+1) (.raise err, frame env :: stack) : M w Ret) =
        Machine.run true n (.raise err, stack)) :
    Returns w (frame e :: k) (frame e' :: l) := by
  constructor
  · intro n v
    cases n with
    | zero => rfl
    | succ n =>
      rw [value, value]
      simp only [putRef_agree _ same]
      let write : M w Val := do
        let result ← compute n v
        putRef (Machine.call true n) e' ref result
        pure result
      simpa only [write, bind_assoc, pure_bind] using
        OrderedGlobalRead.resumeRead write k l n (ret.value n) (ret.raised n)
  · intro n err
    cases n with
    | zero => rfl
    | succ n => rw [raised, raised, ret.raised]

private theorem assignPut {ref : Ref} (same : Agree ref.names e e') (ret : Returns w k l) :
    Returns w (.assignPut e ref :: k) (.assignPut e' ref :: l) :=
  put same ret (fun env => .assignPut env ref) (fun _ v => pure v)
    (fun _ _ _ _ => rfl) (fun _ _ _ _ => rfl)

/-- Simple [assignment](https://tc39.es/ecma262/#sec-assignment-operators-runtime-semantics-evaluation)
to an identifier evaluates the RHS before checking writability. -/
theorem Scoped.assignName (x : Name) (value : Scoped rhs) : Scoped (.assign (.var x) rhs) := by
  intro w e e' agree k l ret n
  match n with
  | 0 | 1 | 2 => rfl
  | n+3 =>
    have target : Agree (Ref.name x).names e e' := agree.mono fun _ hx => List.mem_append_left _ hx
    exact value (agree.mono fun _ hx => List.mem_append_right _ hx) (assignPut target ret) n

private theorem putOp {ref : Ref} (same : Agree ref.names e e') (ret : Returns w k l)
    (op : BinOp) (old : Val) :
    Returns w (.assignOpRhs e ref op old :: k) (.assignOpRhs e' ref op old :: l) := by
  exact put same ret (fun env => .assignOpRhs env ref op old)
    (fun n v => applyBinary (Machine.call true n) op old v)
    (fun _ _ _ _ => rfl) (fun _ _ _ _ => rfl)

/-- Compound [assignment](https://tc39.es/ecma262/#sec-assignment-operators-runtime-semantics-evaluation)
to an identifier. [GetValue](https://tc39.es/ecma262/#sec-getvalue) saves the
old value before the RHS can overwrite it. An abrupt read skips the RHS;
an abrupt RHS or binary operation skips PutValue. -/
theorem Scoped.assignOpName (x : Name) (op : BinOp) (value : Scoped rhs) :
    Scoped (.assignOp (.var x) op rhs) := by
  intro w e e' agree k l ret n
  match n with
  | 0 | 1 | 2 => rfl
  | n+3 =>
    have target : Agree (Ref.name x).names e e' := agree.mono fun _ hx => List.mem_append_left _ hx
    have right : Agree rhs.free e e' := agree.mono fun _ hx => List.mem_append_right _ hx
    let next (env : Env) : M w Next := do
      let old ← getRef (Machine.call true n) env (.name x)
      pure (.expr env rhs, [.assignOpRhs env (.name x) op old])
    change (Next.over k <$> guarded (next e) >>= Machine.run true n) =
      (Next.over l <$> guarded (next e') >>= Machine.run true n)
    funext s
    simp only [next, getRef_agree _ target, map_eq_pure_bind, guarded, attempt, M.bind_apply]
    cases getRef (Machine.call (W := w) true n) e' (.name x) s with
    | ok old t => exact congrFun (value right (putOp target ret op old) n) t
    | throw err t => exact congrFun (ret.raised n err) t
    | _ => rfl

/-- [EvaluatePropertyAccessWithExpressionKey](https://tc39.es/ecma262/#sec-evaluate-property-access-with-expression-key)
and simple [assignment](https://tc39.es/ecma262/#sec-assignment-operators-runtime-semantics-evaluation).
[GetValue](https://tc39.es/ecma262/#sec-getvalue) supplies the base and
key, never the old property value. The machine saves both in a Reference
Record before evaluating the RHS; its modeled key conversion is in setProp.
This covers member targets, excluding super and compound assignment. -/
theorem Scoped.assignMember (receiver : Scoped base) (property : Scoped key) (value : Scoped rhs) :
    Scoped (.assign (.member base key) rhs) := by
  intro w e e' agree k l ret n
  match n with
  | 0 | 1 => rfl
  | n+2 =>
    have target : Agree (base.free ++ key.free) e e' :=
      agree.mono fun x hx => List.mem_append_left _ hx
    have right : Agree rhs.free e e' := agree.mono fun x hx => List.mem_append_right _ hx
    have pending : Returns w (.assignTarget e rhs :: k) (.assignTarget e' rhs :: l) := by
      constructor
      · intro m v
        cases m <;> rfl
      · intro m t
        cases m with
        | zero => rfl
        | succ m => exact ret.raised m t
    refine operands receiver property target pending (fun env => .targetBase env key)
      Frame.targetKey ?_ (fun _ _ _ _ => rfl) (fun _ _ _ _ => rfl) n
    intro obj
    constructor
    · intro m name
      match m with
      | 0 | 1 => rfl
      | m+2 =>
        have prop : Agree (Ref.prop obj name).names e e' := agree.mono fun _ hx => by cases hx
        exact value right (assignPut prop ret) m
    · intro m t
      cases m with
      | zero => rfl
      | succ m => exact pending.raised m t

end EsmSplit.Approaches.Operations.MachineScope

end

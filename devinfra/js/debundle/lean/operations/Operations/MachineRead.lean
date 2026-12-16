module

public import EsmSplit.CoreJS.CellsAgree
public import EsmSplit.CoreJS.Machine
public import EsmSplit.CoreJS.OwnData
public import EsmSplit.CoreJS.PrimitiveLiteral
import EsmSplit.CoreJS.SuspendingFuel

public section

namespace EsmSplit.Approaches.Operations.MachineProjection

open CoreJS CoreJS.Machine

variable {w : World} {s : State w} {env : Env} {a b : Expr} {x y v : Val} {i j : Nat}

/-- A projection is relative to the reached store. It consumes exactly the
expression's own transitions, preserving the state and the saved frames. -/
@[expose] def Reads (s : State w) (env : Env) (a : Expr) (cost : Nat) (v : Val) : Prop :=
  ∀ k n, Machine.run (n + cost) (.expr env a, k) s = Machine.run n (.ret (.val v), k) s

/-- At the read cost there are no ticks left to observe the returned value
or resume a saved frame. A smaller budget cannot have finished either. -/
theorem Reads.fuel (read : Reads s env a i v) (k : List Frame) {n : Nat} (bound : n ≤ i) :
    Machine.run n (.expr env a, k) s = .fuel := by
  have atCost := read k 0
  rw [Nat.zero_add] at atCost
  rcases (Machine.Suspending.mono n i bound).run (.expr env a, k) s with empty | same
  · exact empty
  · exact same.trans atCost

/-- Charge the read once at any budget. Truncated subtraction gives the
zero-tick run when the read exhausts the budget. -/
theorem Reads.run (read : Reads s env a i v) (k : List Frame) (n : Nat) :
    Machine.run n (.expr env a, k) s = Machine.run (n - i) (.ret (.val v), k) s := by
  rcases Nat.le_total i n with enough | short
  · simpa only [Nat.sub_add_cancel enough] using read k (n - i)
  · rw [Nat.sub_eq_zero_of_le short]
    exact read.fuel k short

/-- With no pending frames, one tick beyond the cost observes the value. -/
theorem Reads.result (read : Reads s env a i v) (n : Nat) :
    Machine.run n (.expr env a, []) s = if i < n then .ok (.val v) s else .fuel := by
  split
  · rw [read.run, show n - i = (n - i - 1) + 1 by omega]
    rfl
  · exact read.fuel [] (by omega)

theorem Reads.literal (lit : a.literalValue? = some v) : Reads s env a 1 v := by
  intro k n
  cases a <;> simp only [Expr.literalValue?, Option.some.injEq, reduceCtorEq] at lit <;>
    subst v <;> rfl

private theorem resumeValue {m : M w Val} (hit : m s = .ok v s) (k : List Frame) (n : Nat) :
    ((Next.over k <$> guarded (do give (.val (← m)))) >>= Machine.run n) s =
      Machine.run n (.ret (.val v), k) s := by
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply, hit]
  rfl

theorem Reads.named {name : Name} (live : readVar env name s = .ok v s) : Reads s env (.var name) 1 v :=
  fun k n => resumeValue live k n

/-- [GetValue](https://tc39.es/ecma262/#sec-getvalue) for a computed member:
the receiver can allocate. Evaluate the key and perform the property
read in the receiver's resulting state. -/
theorem memberRun {t : State w}
    (base : ∀ k n, Machine.run (n+i) (.expr env a, k) s = Machine.run n (.ret (.val x), k) t)
    (key : Reads t env b 1 y) (get : ∀ n, getProp (Machine.call n) x y t = .ok v t) :
    ∀ k n, Machine.run (n+(i+4)) (.expr env (.get a b), k) s = Machine.run n (.ret (.val v), k) t := by
  intro k n
  rw [show n + (i + 4) = n + 3 + i + 1 by omega]
  change Machine.run (n + 3 + i) (.expr env a, .getBase env b :: k) s = _
  rw [base]
  change Machine.run (n + 1 + 1) (.expr env b, .getKey x :: k) t = _
  rw [key]
  exact resumeValue (get n) k n

theorem Reads.member (base : Reads s env a i x) (key : Reads s env b 1 y)
    (get : ∀ n, getProp (Machine.call n) x y s = .ok v s) :
    Reads s env (.get a b) (i + 4) v :=
  memberRun base key get

/-- Ordinary unary evaluation enters the operand and resumes its frame.
The typeof identifier case instead performs a special reference lookup. -/
theorem Reads.unary {op : UnOp} (arg : Reads s env a i x) (ordinary : op ≠ .typeof)
    (hit : unop s op x = .ok v) : Reads s env (.unary op a) (i + 2) v := by
  intro k n
  rw [show n + (i + 2) = n+1+i+1 by omega]
  have enter : Machine.run (n+1+i+1) (.expr env (.unary op a), k) s =
      Machine.run (n+1+i) (.expr env a, .unaryOperand op :: k) s := by
    cases op <;> first | contradiction | rfl
  rw [enter, arg]
  exact resumeValue (m := do lift (unop (← getState) op x)) (by
    simp only [M.bind_apply, getState, hit]
    rfl) k n

/-- [Unary Minus](https://tc39.es/ecma262/#sec-unary-minus-operator) and
[Unary Plus](https://tc39.es/ecma262/#sec-unary-plus-operator) on Numbers
need no conversion hooks. Logical NOT uses
[ToBoolean](https://tc39.es/ecma262/#sec-toboolean), which can depend on
the world's HTMLDDA status for a host value. The void operator still
requires the operand to be evaluated. -/
private def directUnary : UnOp → Val → Bool
  | .neg, .num _ | .pos, .num _ | .void, _ => true
  | .not, .host _ => false
  | .not, _ => true
  | _, _ => false

/-- Decide once using the production operator. Replay its result after
the same operand read in any state, world or presentation. -/
def unary? (s : State w) (op : UnOp) (x : Val) :
    Option {v // ∀ {world : World} {t : State world} {env : Env} {a : Expr} {i : Nat},
      Reads t env a i x → Reads t env (.unary op a) (i + 2) v} := do
  if safe : directUnary op x then
    match hit : unop s op x with
    | .ok v => return ⟨v, by
      intro world t env a i arg
      apply arg.unary
      · intro h
        subst op
        contradiction
      · cases op <;> first | exact hit | contradiction | cases x <;> first | exact hit | contradiction⟩
    | .error _ => none
  else none

theorem Reads.binary {op : BinOp} (left : Reads s env a i x) (right : Reads s env b j y)
    (operation : ∀ n, applyBinary (Machine.call n) op x y s = .ok v s) :
    Reads s env (.binary op a b) (1 + j + 1 + i + 1) v := by
  intro k n
  simp only [← Nat.add_assoc]
  change Machine.run (n + 1 + j + 1 + i) (.expr env a, .binaryLeft env op b :: k) s = _
  rw [left]
  change Machine.run (n + 1 + j) (.expr env b, .binaryRight op x :: k) s = _
  rw [right]
  exact resumeValue (operation n) k n

/-- [Evaluation of Comma Operator](https://tc39.es/ecma262/#sec-comma-operator):
evaluate the left expression, discard its value, then evaluate the right
expression. The state-preserving read relation lets both subreads share the
same reached state. -/
private theorem sequenceFrame {k : List Frame} {n : Nat} :
    Machine.run (n + 1) (.ret (.val x), .seqLeft env b :: k) s =
      Machine.run n (.expr env b, k) s := by
  change ((Next.over k <$> guarded (do
      let _ ← (pure x : M w Val)
      pure (.expr env b, []))) >>= Machine.run n) s = _
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  rfl

theorem Reads.sequence (left : Reads s env a i x) (right : Reads s env b j v) :
    Reads s env (.seq a b) (i + j + 2) v := by
  intro k n
  rw [show n + (i + j + 2) = (n + j + 1 + i) + 1 by omega]
  have enter : Machine.run ((n + j + 1 + i) + 1) (.expr env (.seq a b), k) s =
      Machine.run (n + j + 1 + i) (.expr env a, .seqLeft env b :: k) s := by rfl
  rw [enter, left (.seqLeft env b :: k) (n + j + 1),
    show n + j + 1 = (n + j) + 1 by omega]
  rw [sequenceFrame]
  exact right k n

/-- A saved conditional test frame applies the same [ToBoolean](https://tc39.es/ecma262/#sec-toboolean)
decision for expression and statement branches. The selected configuration
is generic so both constructs can share this machine law while retaining
their own result and budget proofs. -/
theorem selectedBranch {branch : Bool}
    (truth : toBoolean x w.hostObject = .ok branch) (yes no : Control)
    (k : List Frame) (n : Nat) :
    ∀ t : State w,
      ((Next.over k <$> guarded (do
          if ← lift (toBoolean x w.hostObject) then pure (yes, []) else pure (no, []))) >>= Machine.run n) t =
        Machine.run n (if branch then yes else no, k) t := by
  intro t
  simp only [map_eq_pure_bind, guarded, attempt, M.bind_apply]
  rw [truth]
  cases branch <;> simp [lift, pure, Next.over]

/-- A conditional reads its test and then only the branch selected by
ToBoolean. The test and branch each keep their ordinary machine costs. -/
private theorem conditionalFrame {branch : Bool} {yes no : Expr}
    (truth : toBoolean x w.hostObject = .ok branch) (k : List Frame) (n : Nat) :
    (Machine.run (n + 1) (.ret (.val x), .condTest env yes no :: k) : M w Ret) =
      Machine.run n (.expr env (if branch then yes else no), k) := by
  change ((Next.over k <$> guarded (do
      if ← lift (toBoolean x w.hostObject) then pure (.expr env yes, [])
      else pure (.expr env no, []))) >>= Machine.run n) = _
  funext t
  cases branch <;> simpa using selectedBranch truth (.expr env yes) (.expr env no) k n t

theorem Reads.conditionalTrue (test : Reads s env a i x) (yes : Reads s env b j v)
    (truth : toBoolean x w.hostObject = .ok true) : Reads s env (.cond a b c) (i + j + 2) v := by
  intro k n
  rw [show n + (i + j + 2) = (n + j + 1 + i) + 1 by omega]
  have enter : Machine.run ((n + j + 1 + i) + 1) (.expr env (.cond a b c), k) s =
      Machine.run (n + j + 1 + i) (.expr env a, .condTest env b c :: k) s := by rfl
  rw [enter, test]
  rw [show n + j + 1 = (n + j) + 1 by omega]
  rw [conditionalFrame (env := env) (x := x) (yes := b) (no := c) truth k (n + j)]
  exact yes k n

/-- False conditional tests also skip the unselected branch entirely. -/
theorem Reads.conditionalFalse (test : Reads s env a i x) (no : Reads s env c j v)
    (truth : toBoolean x w.hostObject = .ok false) : Reads s env (.cond a b c) (i + j + 2) v := by
  intro k n
  rw [show n + (i + j + 2) = (n + j + 1 + i) + 1 by omega]
  have enter : Machine.run ((n + j + 1 + i) + 1) (.expr env (.cond a b c), k) s =
      Machine.run (n + j + 1 + i) (.expr env a, .condTest env b c :: k) s := by rfl
  rw [enter, test]
  rw [show n + j + 1 = (n + j) + 1 by omega]
  rw [conditionalFrame (env := env) (x := x) (yes := b) (no := c) truth k (n + j)]
  exact no k n

/-- [ApplyStringOrNumericBinaryOperator](https://tc39.es/ecma262/#sec-applystringornumericbinaryoperator)
on the direct path. Rule out object addition before using a successful
operator result in the current world's host identity table. -/
theorem Reads.directBinary {op : BinOp} (left : Reads s env a i x) (right : Reads s env b j y)
    (direct : objectAddition op x y = false) (hit : binop op x y w.hostObject = .ok v) :
    Reads s env (.binary op a b) (1 + j + 1 + i + 1) v :=
  Reads.binary left right fun _ => by
    simp only [applyBinary, direct, Bool.false_eq_true, ↓reduceIte, hit]
    rfl

/-- The global reference must already be known to return normally and
preserve the state. No host binding or property is assumed here. -/
theorem Reads.globalRef {name : String} (live : readObservedRef (.binding name) s = .ok v s) :
    Reads s env (.prim (.globalRef name) []) 3 v :=
  fun k n => resumeValue (m := readObservedRef (.binding name)) live k n

/-- Revalidate at each current prefix. Adjacent cell-only effects preserve
the heap, but must also leave every read binding unchanged. -/
structure Projection (s : State w) (env : Env) (e : Expr) where
  cells : List Addr
  value : Val
  cost : Nat
  replay : ∀ t : State w, CellsAgree (· ∈ cells) t s → t.heap = s.heap → Reads t env e cost value

/-- Four additional transitions per static member: enter the base,
resume it, evaluate the key and perform the read. The root costs one. -/
@[expose] def pathExtra : Expr → Nat
  | .get base _ => pathExtra base + 4
  | _ => 0

/-- A path depends on its root cell and each ordinary receiver traversed.
The caller chooses which heap addresses are stable across the peer. -/
structure Path (stable : Addr → Prop) (s : State w) (env : Env) (e : Expr) where
  root : Addr
  value : Val
  replay : ∀ {v : World} (t : State v), t.cellAt root = s.cellAt root →
    (∀ a, stable a → t.objAt a = s.objAt a) → Reads t env e (pathExtra e + 1) value

private theorem converted {key : String} {after : State w} {world : World}
    (hit : toKey y s = .ok (.str key) after) (t : State world) :
    toKey y t = .ok (.str key) t := by
  unfold toKey at hit ⊢
  suffices ∀ result : Except Abort PropertyKey, lift result s = .ok (.str key) after →
      lift result t = .ok (.str key) t from this _ hit
  intro result hit
  cases result with
  | ok => cases hit; rfl
  | error err => cases err <;> cases hit

/-- [ToPropertyKey](https://tc39.es/ecma262/#sec-topropertykey) for
primitive inputs yielding a String. Reads and own data definitions share
the same conversion; object coercions and Symbol results are excluded. -/
def stringKey? (s : State w) (raw : Val) :
    Option {key : String // ∀ {world : World} (t : State world), toKey raw t = .ok (.str key) t} :=
  match hit : toKey raw s with
  | .ok (.str key) _ => some ⟨key, fun t => converted hit t⟩
  | _ => none

/-- [OrdinaryGet](https://tc39.es/ecma262/#sec-ordinaryget) on a literal
key and an own data descriptor. Replay needs only the stable receivers. -/
structure OwnMember (stable : Addr → Prop) (s : State w) (receiver : Val) (index : Expr) where
  key : Val
  value : Val
  literal : index.literalValue? = some key
  get : ∀ {world : World} (t : State world), (∀ a, stable a → t.objAt a = s.objAt a) →
    ∀ n, getProp (Machine.call n) receiver key t = .ok value t

def ownMember? (stable : Addr → Prop) [DecidablePred stable] (s : State w) (receiver : Val) (index : Expr) :
    Option (OwnMember stable s receiver index) := do
  let some ⟨raw, lit⟩ := index.literalValue?.attach | none
  let ⟨key, convertedKey⟩ ← stringKey? s raw
  match address : receiver with
  | .obj addr =>
    if safe : stable addr then
      match found : s.objAt addr with
      | some obj =>
        match plain : obj.proxy, field : obj.props.lookup (.str key) with
        | none, some (.data value _ _ _) =>
          return ⟨raw, value, lit, by
            intro _ t heap n
            rw [address]
            change (toKey raw >>= getFrom (Machine.call n) addr (.obj addr)) t = _
            rw [M.bind_apply, convertedKey t]
            exact getProp_ownData _ ((heap addr safe).trans found) plain field⟩
        | _, _ => none
      | none => none
    else none
  | _ => none

/-- GetValue (#sec-getvalue) at a live binding, followed by OrdinaryGet
(#sec-ordinaryget) restricted to own data properties. A proxy, accessor,
inherited property or unstable intermediate receiver rejects the path. -/
def path? (stable : Addr → Prop) [DecidablePred stable] (s : State w) (env : Env) :
    (e : Expr) → Option (Path stable s env e)
  | .var name => do
    match linked : env.vars.lookup name with
    | none => none
    | some src =>
      match live : s.cellAt src with
      | some ⟨some v, _⟩ =>
        return ⟨src, v, fun t same _ => Reads.named (by
          simp only [readVar, linked, M.bind_apply, getState, same.trans live]
          rfl)⟩
      | _ => none
  | .get base index => do
    let parent ← path? stable s env base
    let field ← ownMember? stable s parent.value index
    return ⟨parent.root, field.value, fun t same heap =>
      Reads.member (parent.replay t same heap) (Reads.literal field.literal) (field.get t heap)⟩
  | _ => none

def projectPath (s : State w) (env : Env) (e : Expr) : Option (Projection s env e) := do
  let path ← path? (fun _ => True) s env e
  return ⟨[path.root], path.value, pathExtra e + 1, fun t agree heap =>
    path.replay t (agree path.root (by simp)) fun _ _ => by simp only [State.objAt, heap]⟩

def atom (s : State w) (env : Env) : (e : Expr) → Option (Projection s env e)
  | .var name => projectPath s env (.var name)
  | e =>
    match lit : e.literalValue? with
    | some v => some ⟨[], v, 1, fun _ _ _ => Reads.literal lit⟩
    | none => none

end EsmSplit.Approaches.Operations.MachineProjection

end

module

public import EsmSplit.CoreJS.ObjectModel

@[expose] public section

namespace Debundle.Checker.InferredName

open CoreJS

/-- NamedEvaluation of an anonymous definition. An explicit inner name
belongs to the definition, independent of the assignment target. -/
def anonymous : Expr → Option DisplayName
  | .func f => if f.self then none else some f.display
  | .cls name false .. | .derived name false .. => some name
  | _ => none

/- Collect the names actually assigned to x in the linked code. Never look
through a deferred body as though it were an empty block. For syntax outside
this traversal we can skip a subtree only if it cannot reach x. -/
mutual
partial def expression (x : Name) (e : Expr) : Option (List DisplayName) := do
  let visit := expression x
  match e with
  | .assign (.var y) rhs | .assignLogical (.var y) _ rhs =>
    let here := if x == y then (anonymous rhs).toList else []
    return here ++ (← visit rhs)
  | .func f => functionBody x f
  | .cls _ _ ctor members => return (← functionBody x ctor) ++ (← members.flatMapM (member x))
  | .derived _ _ parent members none => return (← visit parent) ++ (← members.flatMapM (member x))
  | .seq a b | .logical _ a b | .binary _ a b | .get a b => return (← visit a) ++ (← visit b)
  | .cond c a b => return (← visit c) ++ (← visit a) ++ (← visit b)
  | .call f args | .new f args => return (← visit f) ++ (← args.flatMapM visit)
  | .callMethod o k args => return (← visit o) ++ (← visit k) ++ (← args.flatMapM visit)
  | .arr args | .prim _ args => args.flatMapM visit
  | .unary _ a | .spreadArg a => visit a
  | .var _ => some []
  | _ => if e.free.contains x then none else some []

partial def functionBody (x : Name) (f : Func) : Option (List DisplayName) :=
  match f with
  | .opaque _ _ _ _ _ _ free _ => if free.contains x then none else some []
  | _ => f.body.flatMapM (statement x)

partial def member (x : Name) : ClassMember → Option (List DisplayName)
  | .method _ k f | .getter _ k f | .setter _ k f => do return (← expression x k) ++ (← functionBody x f)
  | .field _ k v => do return (← expression x k) ++ (← expression x v)
  | .staticBlock f => functionBody x f

partial def statement (x : Name) (s : Stmt) : Option (List DisplayName) := do
  match s with
  | .funDecl f => functionBody x f
  | .expr e | .decl _ _ e | .ret e | .throw e => expression x e
  | .block ss => ss.flatMapM (statement x)
  | .ite c a b => return (← expression x c) ++ (← statement x a) ++ (← statement x b)
  | .opaque .. => none
  | _ => if s.free.contains x then none else some []
end

/-- Require one binding-derived name per source assignment in this unit.
A missing site, placeholder, fixed spelling or key of another module fails. -/
def covers (key : DisplayKey) (count : Nat) (s : Stmt) : Bool :=
  match statement key.spelling s with
  | none => false
  | some names => names.length == count && names.all (· == .binding key)

/-- All names collected by an accepted unit yield the same display-backed
SetFunctionName property. Reading it consults the common display. -/
theorem covers_property {key : DisplayKey} {count : Nat} {s : Stmt}
    (ok : covers key count s) :
    ∃ names, statement key.spelling s = some names ∧ names.length = count ∧
      ∀ name ∈ names, name.property = .named key false false true := by
  unfold covers at ok
  split at ok
  · contradiction
  · rename_i names h
    simp only [Bool.and_eq_true, beq_iff_eq, List.all_eq_true] at ok
    exact ⟨names, h, ok.1, fun name mem => by rw [ok.2 name mem]; rfl⟩

end Debundle.Checker.InferredName

end

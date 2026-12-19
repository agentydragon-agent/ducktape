module

public import EsmSplit.CoreJS.UnitMatch

public section

namespace EsmSplit.Approaches.Operations.CandidateAgreement

open CoreJS CoreJS.LinkedBehavior

/-- An exact comparison checks spelling and structure, and checks each free
name against the two real scope indices. The witness has no runtime name list. -/
private abbrev Covers (a b : ScopeIndex) (xs : List Name) :=
  ∀ x ∈ xs, a.map[x]? = b.map[x]?

private abbrev Match {α : Type} (free : α → List Name) (a b : ScopeIndex) (x y : α) :=
  Option (PLift (x = y ∧ Covers a b (free x)))

private theorem append {a b : ScopeIndex} {xs ys : List Name} (l : Covers a b xs) (r : Covers a b ys) :
    Covers a b (xs ++ ys) := fun x h => (List.mem_append.mp h).elim (l x) (r x)

private def name (a b : ScopeIndex) (x y : Name) : Match (fun z => [z]) a b x y := do
  let ⟨eq⟩ ← SyntaxMatch.scalarEq x y
  if h : a.map[x]? = b.map[x]? then
    return ⟨eq, fun _ hz => (List.mem_singleton.mp hz) ▸ h⟩
  none

/-- At a binding construct the canonical free-name analysis handles scope
subtraction. A disagreement here is final, just as at an inline variable. -/
private def checked {α} (free : α → List Name) (eq : SyntaxMatch.MatchEq α)
    (a b : ScopeIndex) (x y : α) : Match free a b x y := do
  let ⟨same⟩ ← eq x y
  if h : (free x).all (fun z => a.map[z]? == b.map[z]?) then
    return ⟨same, fun z hz => beq_iff_eq.mp (List.all_eq_true.mp h z hz)⟩
  none

mutual
private def expr (a b : ScopeIndex) : (x y : Expr) → Match Expr.free a b x y
  | .var x, .var y => do
    let ⟨eq, hits⟩ ← name a b x y
    return ⟨congrArg Expr.var eq, hits⟩
  | .binary op l r, .binary op' l' r' => do
    let ⟨o⟩ ← SyntaxMatch.scalarEq op op'
    let ⟨hl, left⟩ ← expr a b l l'
    let ⟨hr, right⟩ ← expr a b r r'
    return ⟨by rw [o, hl, hr], append left right⟩
  | .get l r, .get l' r' => do
    let ⟨hl, left⟩ ← expr a b l l'
    let ⟨hr, right⟩ ← expr a b r r'
    return ⟨by rw [hl, hr], append left right⟩
  | .unary op x, .unary op' y => do
    let ⟨o⟩ ← SyntaxMatch.scalarEq op op'
    let ⟨eq, h⟩ ← expr a b x y
    return ⟨by rw [o, eq], h⟩
  | .call f args, .call g args' => do
    let ⟨fnEq, fnNames⟩ ← expr a b f g
    let ⟨argsEq, names⟩ ← exprs a b args args'
    return ⟨by rw [fnEq, argsEq], append fnNames names⟩
  | x, y => checked Expr.free SyntaxMatch.exprEq a b x y

private def exprs (a b : ScopeIndex) : (xs ys : List Expr) → Match freeExprs a b xs ys
  | [], [] => some ⟨rfl, by simp [Covers, freeExprs]⟩
  | x :: xs, y :: ys => do
    let ⟨eq, head⟩ ← expr a b x y
    let ⟨rest, tail⟩ ← exprs a b xs ys
    return ⟨by rw [eq, rest], append head tail⟩
  | _, _ => none
end

private def stmt (a b : ScopeIndex) : (x y : Stmt) → Match Stmt.free a b x y
  | .decl k x v, .decl k' y v' => do
    let ⟨kind⟩ ← SyntaxMatch.scalarEq k k'
    let ⟨dest, head⟩ ← name a b x y
    let ⟨value, tail⟩ ← expr a b v v'
    return ⟨by rw [kind, dest, value], append head tail⟩
  | .expr x, .expr y => do
    let ⟨eq, h⟩ ← expr a b x y
    return ⟨congrArg Stmt.expr eq, h⟩
  | x, y => checked Stmt.free SyntaxMatch.stmtEq a b x y

/-- Preserve the module receiver restriction, home object and occurrence ID.
The full row witness uses lookup in the actual environments, including misses. -/
def unit? (u v : LinkedUnit) (a b : ScopeIndex) (ha : a.vars = u.env.vars) (hb : b.vars = v.env.vars) :
    Option (PLift (SameUnit u v)) := do
  let ⟨tag⟩ ← SyntaxMatch.scalarEq u.id v.id
  let ⟨syntaxEq, names⟩ ← stmt a b u.stmt v.stmt
  let .isTrue r := decEq u.env.this .undef | none
  let .isTrue s := decEq v.env.this .undef | none
  if home : u.env.home = v.env.home then
    return ⟨tag, syntaxEq, r.trans s.symm, home, fun x hx => by
      rw [← ha, ← hb, ← a.exact, ← b.exact]
      exact names x hx⟩
  none

/-- Keep each side's previous ScopeIndex just as in the original row walk. -/
def units? (left right : Option ScopeIndex) : (us vs : List LinkedUnit) → Option (PLift (SameUnits us vs))
  | [], [] => some ⟨.nil⟩
  | u :: us, v :: vs => do
    let ⟨a, ha⟩ := ScopeIndex.of u.env.vars left
    let ⟨b, hb⟩ := ScopeIndex.of v.env.vars right
    let ⟨head⟩ ← unit? u v a b ha hb
    let ⟨tail⟩ ← units? (some a) (some b) us vs
    return ⟨.cons head tail⟩
  | _, _ => none

end EsmSplit.Approaches.Operations.CandidateAgreement

end

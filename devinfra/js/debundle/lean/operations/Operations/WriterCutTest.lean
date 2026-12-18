module

public import Operations.WriterCut

@[expose] public section

namespace EsmSplit.Approaches.Operations.WriterCutTest

open SemanticCut WriterCut

inductive Row where
  | seed | first | guardRead | overwrite
  deriving DecidableEq

open Row

private theorem allRows {P : Row → Prop} :
    (∀ x, P x) ↔ P seed ∧ P first ∧ P guardRead ∧ P overwrite :=
  ⟨fun h => ⟨h _, h _, h _, h _⟩, fun h x => by cases x <;> simp_all⟩

def pos : Row → Nat
  | seed => 0 | first => 1 | guardRead => 2 | overwrite => 3

-- One shared resource; the second reader consults it only in its guard.
def reads (charge : Bool) (r : Row) (_ : Unit) : Prop :=
  r = first ∨ (charge = true ∧ r = guardRead)
def writes (r : Row) (_ : Unit) : Prop := r = seed ∨ r = overwrite

def edge (charge : Bool) (x y : Row) : Prop :=
  pos x < pos y ∧ ((writes x () ∧ (reads charge y () ∨ writes y ())) ∨
    (reads charge x () ∧ writes y ()))

private theorem deps : OrdersReads (edge true) pos (reads true) writes where
  producer lt w r := ⟨lt, Or.inl ⟨w, Or.inl r⟩⟩
  clobber lt r w := ⟨lt, Or.inr ⟨r,w⟩⟩

abbrev empty : Row → Prop := fun _ => False

/-- Either reader may go first, but even the second reader has the seed and
not the overwrite in its cut, whatever legal prefix actually ran. -/
theorem twoReaders {pre : List Row} {r : Row} (reader : r = first ∨ r = guardRead)
    (legal : Legal (edge true) empty pre)
    (enabled : Enabled (edge true) (pre.foldl add empty) r) :
    pre.foldl add empty seed ∧ ¬pre.foldl add empty overwrite := by
  have closed : ClosedUnder (edge true) (pre.foldl add empty) :=
    closedAfter (D := empty) (by intro x y xy impossible; exact impossible) legal
  have read : reads true r () := reader.imp_right (fun h => ⟨rfl,h⟩)
  have slots (x y : Row) : pos x = pos y → x = y := by cases x <;> cases y <;> decide
  have earlier := writerAtCut deps closed enabled read (Or.inl rfl : writes seed ()) (slots _ _)
  have later := writerAtCut deps closed enabled read (Or.inr rfl : writes overwrite ()) (slots _ _)
  rcases reader with rfl | rfl <;> exact ⟨earlier.2 (by decide), mt later.1 (by decide)⟩

def seedStillLive (pre : List Row) : Bool :=
  pre.foldl (fun live r => match r with
    | seed => true | overwrite => false | _ => live) false

/-- Omitting the guard read admits a complete order in which that guard is false.
Charging it admits the reversed readers, but rejects the intervening overwrite. -/
theorem guardControl :
    Legal (edge true) empty [seed, guardRead, first, overwrite] ∧
    Legal (edge false) empty [seed, first, overwrite, guardRead] ∧
    ¬Legal (edge true) empty [seed, first, overwrite, guardRead] ∧
    seedStillLive [seed, first] = true ∧ seedStillLive [seed, first, overwrite] = false := by
  simp [Legal, Enabled, add, allRows, empty, edge, reads, writes, pos, seedStillLive]

end EsmSplit.Approaches.Operations.WriterCutTest

end

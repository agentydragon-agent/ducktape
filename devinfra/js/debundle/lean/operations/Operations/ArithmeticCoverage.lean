module

public import Operations.SourceAdvance
public import Operations.ArithmeticExchange

public section

namespace EsmSplit.Approaches.Operations.ArithmeticCoverage

open CoreJS CoreJS.LinkedBehavior ScheduleFrontier ArithmeticPlacement

private theorem readExact (env : Env) (e : Expr) : ∀ ks, ArithmeticScan.reads env e = some ks →
    ks = (ArithmeticFrame.operands env e).map ScalarSchedule.key ∧ ArithmeticFrame.inner env e = [] := by
  fun_induction ArithmeticScan.reads env e
  case case1 => simp [ArithmeticScan.reads, ArithmeticFrame.operands, ArithmeticFrame.inner]
  case case2 x =>
    cases h : env.vars.lookup x <;> simp [ArithmeticScan.reads, ArithmeticFrame.operands, ArithmeticFrame.inner, h]
  case case3 l r ihl ihr =>
    cases hl : ArithmeticScan.reads env l <;> cases hr : ArithmeticScan.reads env r <;>
      simp_all [ArithmeticScan.reads, ArithmeticFrame.operands, ArithmeticFrame.inner]
  case case4 l r ihl ihr =>
    cases hl : ArithmeticScan.reads env l <;> cases hr : ArithmeticScan.reads env r <;>
      simp_all [ArithmeticScan.reads, ArithmeticFrame.operands, ArithmeticFrame.inner]
  case case5 => simp_all [ArithmeticScan.reads]

/-- The scan and the replay derivation use the same ordered key lists,
including repetitions when names resolve to the same cell. -/
theorem exactKeys {u : LinkedUnit} {acc} (hit : ArithmeticScan.footprint u = some acc) :
    acc.reads = (ArithmeticFrame.reads u).map ScalarSchedule.key ∧
    acc.writes = (ArithmeticFrame.writes u).map ScalarSchedule.key := by
  obtain ⟨id,stmt,env⟩ := u
  cases stmt <;> try contradiction
  case decl kind name rhs =>
    cases dest : env.vars.lookup name <;> cases kind <;>
      simp [ArithmeticScan.footprint, dest] at hit
    all_goals
      split at hit
      · rename_i x e
        cases loc : env.vars.lookup x <;> cases rd : ArithmeticScan.reads env e <;> simp [loc, rd] at hit
        subst acc
        simp [ArithmeticFrame.reads, ArithmeticFrame.writes, ArithmeticFrame.operands, ArithmeticFrame.inner,
          loc, dest, (readExact _ _ _ rd).1]
      · cases rd : ArithmeticScan.reads env rhs <;> simp [rd] at hit
        subst acc
        simp [ArithmeticFrame.reads, ArithmeticFrame.writes, (readExact _ _ _ rd).1,
          (readExact _ _ _ rd).2, dest]

theorem frame {s u acc} (hit : ArithmeticScan.footprint u = some acc) (b : Budget s [u]) :
    ArithmeticExchange.Frame b acc := by
  obtain ⟨r,w⟩ := exactKeys hit
  obtain ⟨f,hd,hm⟩ := ArithmeticFrame.recipe b
  apply ArithmeticExchange.frameOfValue b (ArithmeticFrame.reads u) (ArithmeticFrame.writes u) f.value
    (fun _ h => r ▸ List.mem_map_of_mem h) (fun _ h => w ▸ List.mem_map_of_mem h) f.reference
  intro t same
  obtain ⟨b',next,d,m⟩ := f.atState t same
  exact ⟨b',next,d.trans hd,m.trans hm⟩

/-- Build the table once, with the same slot-to-row function as the semantic
plan. Looking up a slot outside the source never yields an access. -/
@[expose] def effects (row : Nat → LinkedUnit) (n : Nat) : Nat → Effect :=
  let table := Array.ofFn (fun i : Fin n => ArithmeticScan.footprint (row i.val))
  fun i => (table[i]?).join

theorem hitRow {row n i acc} (hit : effects row n i = some acc) :
    ArithmeticScan.footprint (row i) = some acc := by
  by_cases h : i < n
  · simpa [effects, Array.getElem?_eq_getElem, h] using hit
  · simp [effects, Array.getElem?_eq_none, h] at hit

theorem cover (row : Nat → LinkedUnit) (n : Nat) (before : Nat → State World.probe) :
    ArithmeticAdvance.Covers (ArithmeticAdvance.traceOf before row) (effects row n) := by
  intro i acc hit
  obtain ⟨r,w⟩ := exactKeys (hitRow hit)
  exact ⟨fun _ h => r ▸ List.mem_map_of_mem h, fun _ h => w ▸ List.mem_map_of_mem h⟩

theorem framed (row : Nat → LinkedUnit) (n : Nat) {i acc} (hit : effects row n i = some acc)
    {s} (b : Budget s [row i]) : ArithmeticExchange.Frame b acc :=
  frame (hitRow hit) b

end EsmSplit.Approaches.Operations.ArithmeticCoverage

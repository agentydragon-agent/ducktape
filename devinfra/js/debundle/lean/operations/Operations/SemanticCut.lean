module

public import Operations.MachineExchange
public import EsmSplit.CoreJS.IndepSwap
public import EsmSplit.CoreJS.OrderedRows

public section

namespace EsmSplit.Approaches.Operations.SemanticCut

open CoreJS

variable {w : World} {a b : LinkedUnit} {s : State w}

/-- Only normal prefix completions owe a local diamond. The common suffix
sees the whole result, including the store on an abrupt exit. Apply this
at the prefix of the current exchange, which can differ from the source. -/
theorem exchange (run : List LinkedUnit → M w Unit)
    (append : ∀ xs ys, run (xs ++ ys) = (run xs >>= fun _ => run ys))
    (pre tail : List LinkedUnit)
    (diamond : ∀ t, run pre s = .ok () t → run [a,b] t = run [b,a] t) :
    run (pre ++ a :: b :: tail) s = run (pre ++ b :: a :: tail) s := by
  rw [append, append pre (b :: a :: tail), M.bind_apply, M.bind_apply]
  cases hit : run pre s with
  | ok u t =>
    cases u
    change run ([a,b] ++ tail) t = run ([b,a] ++ tail) t
    rw [append, append [b,a], M.bind_apply, M.bind_apply, diamond t hit]
  | _ => rfl

/-- This instantiation needs a frame for each reached cut; a frame for
the original link alone is insufficient. Nothing is assumed of the tail. -/
theorem machine (fuel : Nat) (pre tail : List LinkedUnit)
    (frames : ∀ t, Machine.runUnits fuel pre s = .ok () t →
      ∃ (x : MachineExchange.Framed a t) (y : MachineExchange.Framed b t), x.Independent y) :
    Machine.runUnits fuel (pre ++ a :: b :: tail) s =
      Machine.runUnits fuel (pre ++ b :: a :: tail) s := by
  apply exchange (Machine.runUnits fuel)
    (OrderedRows.append _ (Machine.execStmt fuel) (fun _ _ => rfl) rfl) pre tail
  intro t hit
  obtain ⟨x, y, safe⟩ := frames t hit
  exact x.commute y safe fuel


/-- The evaluator has a different fuel metric. Instantiate its own
independence certificate at the reached cut. -/
theorem evaluator (fuel : Nat) (pre tail : List LinkedUnit) (P : State w → Prop)
    (kept : ∀ t, runUnits fuel pre s = .ok () t → P t)
    (pair : IndepSwap.Indep P fuel a b) :
    runUnits fuel (pre ++ a :: b :: tail) s = runUnits fuel (pre ++ b :: a :: tail) s := by
  apply exchange (runUnits fuel)
    (OrderedRows.append _ (execStmt fuel) (fun _ _ => rfl) rfl) pre tail
  intro t hit
  exact pair.swap [] t (kept t hit)

end EsmSplit.Approaches.Operations.SemanticCut

end

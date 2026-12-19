module

public import Operations.OrderedExecution

public section

namespace EsmSplit.Approaches.Operations.LexicalFirstTick

open CoreJS CoreJS.LinkedBehavior

/-- The first tick of a singleton lexical block allocates its local cell but
does not evaluate the initializer. Allocation can stop if its region is absent. -/
theorem block_one (w : World) (s : State w) (env : Env) (id : Nat) (x : Name)
    (rhs : Expr) (rest : List LinkedUnit) (region : id + 1 < s.cells.size) :
    Machine.runUnits 1 ((id, .block [.decl .let_ x rhs], env) :: rest) s = .fuel := by
  let start := { s with region := id + 1 }
  let b : Binding := { value := none, mutable := true }
  let cells := s.cells[id + 1]'region
  let addr : Addr := ⟨id + 1, cells.size⟩
  let next := { start with cells := s.cells.set! (id + 1) (cells.push b) }
  have alloc : newCell b start = .ok addr next := by
    simp only [newCell, start, Array.getElem?_eq_getElem region]
    rfl
  let body := [Stmt.decl .let_ x rhs]
  have enter : enterBlock env body start = .ok { env with vars := (x, addr) :: env.vars } next := by
    unfold enterBlock
    rw [show (lexDecls body).map _ = [(x, b)] by rfl, show funDecls body = [] by rfl]
    simp only [declare, newCells, M.bind_apply, alloc]
    rfl
  rw [Machine.runUnits, M.bind_apply, inRegion_result]
  have stopped : Machine.execStmt 1 env (.block body) start = .fuel := by
    simp only [Machine.execStmt, Machine.run, Machine.Config.stop?, Machine.Config.finished?,
      Machine.Config.pause?, Machine.step, Machine.guarded, attempt, Machine.enter,
      Functor.map, M.bind_apply, enter]
    rfl
  rw [stopped]

/-- Fill exactly the missing bound in the saved ordered proof. Both heads are
checked on full linked rows, and the allocation bound on the target link state. -/
theorem allBounds {p q : Program} (pair : CheckedProbePair p q) (ev : OrderedMachine.Evidence p q)
    {i j : Nat} {x y : Name} {rhs : Expr} {a b : Env} {us vs : List LinkedUnit}
    (left : unitsOf pair.before.linked = (i, .varDecl x, a) :: us)
    (right : unitsOf pair.after.linked = (j, .block [.decl .let_ y rhs], b) :: vs)
    (region : j + 1 < pair.after.ready.cells.size) : SameScheduleFrom 0 p q := by
  intro w d n
  by_cases one : n = 1
  · subst n
    simp only [Nat.add_zero, beforeJobs, M.bind_apply, link_from_probe pair.before w d,
      link_from_probe pair.after w d, left, right]
    exact (show Machine.runUnits 1 ((i, .varDecl x, a) :: us) (linkState w d pair.before.ready) =
      .fuel from rfl).trans (block_one w _ b j y rhs vs region).symm
  · exact ev.before pair n (fun h => (one h).elim) w d

end EsmSplit.Approaches.Operations.LexicalFirstTick
end

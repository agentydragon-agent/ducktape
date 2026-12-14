module

public import ClockBinding.Production
public import EsmSplit.CoreJS.ReadyInitializer

@[expose] public section

namespace ClockBinding

open CoreJS

variable {w : World}

/-- The same host successor and one ordinary lexical initialization.
All other cells, the heap, and pending jobs come from the reached state. -/
def stored (s : State w) (a : Addr) (ms : Float) (next : w.σ) : State w :=
  {s with
    region := 0
    world := {s.world with state := next}
    cells := s.cells.modify a.region (·.modify a.index fun b => {b with value := some (.num ms)})}

/-- Use the linked declaration's real address, not a new singleton frame. -/
theorem store {s : State w} {own : Own w} {env : Env} {x : Name} {id : Nat}
    {a : Addr} {ms : Float} {next : w.σ} (n : Nat)
    (target : env.vars.lookup x = some a)
    (fresh : s.cellAt a = some ⟨none, false⟩)
    (live : Live own {s with region := id + 1})
    (reply : w.talk message s.world.state = (.done (.prim (.num ms)), next)) :
    unitStep (n + 4) (id, .decl .const x now, env) s = .ok .normal (stored s a ms next) ∧
    readVar env x (stored s a ms next) = .ok (.num ms) (stored s a ms next) := by
  constructor
  · have step := evaluate env n live.reads reply
    change ((evalExpr (n + 3) env now >>= fun value => do
      initVar env x value
      pure Flow.normal) >>= fun flow => do
        modifyState fun t => {t with region := 0}
        pure flow) {s with region := id + 1} = _
    simp only [M.bind_apply, step, initVar, target]
    rfl
  · have cell : (stored s a ms next).cellAt a = some ⟨some (.num ms), false⟩ :=
      setCell_self (s := {s with region := 0, world := {s.world with state := next}})
        (v := .num ms) fresh rfl
    simp only [readVar, target, M.bind_apply, getState, cell]
    rfl

end ClockBinding

end

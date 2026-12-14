module

public import EsmSplit.CoreJS.DirectCallSchedule

@[expose] public section

namespace ClockBinding

open CoreJS

/- Start at the linked call sites, after resolution of the clock handle.
   The two declarations retain the answers in distinct immutable cells. -/
def read (id : Nat) (name : Name) (vars : List (Name × Addr)) : LinkedUnit :=
  (id, .decl .const name (.call (.host IntrinsicName.dateNow) []), ⟨vars, .undef, none⟩)

def left : Name × Addr := ("seed", ⟨1, 0⟩)
def right : Name × Addr := ("stamp", ⟨2, 0⟩)

def together := [read 0 "seed" [left, right], read 1 "stamp" [left, right]]
def separated := [read 0 "seed" [left], read 1 "stamp" [right]]

/-- Narrow each scope to its own cell. Preserve the entire result, even for
an unanswered call, a throw, insufficient fuel or a stateful continuation. -/
theorem split {w : World} (fuel : Nat) (rest : List LinkedUnit) :
    (runUnits fuel (together ++ rest) : M w Unit) = runUnits fuel (separated ++ rest) := by
  rw [runUnits_append, runUnits_append]
  have same : SameUnits together separated := by
    refine .cons ⟨rfl, rfl, rfl, rfl, ?_⟩ (.cons ⟨rfl, rfl, rfl, rfl, ?_⟩ .nil)
    all_goals
      intro x hx
      change x ∈ [_] at hx
      obtain rfl := List.mem_singleton.mp hx
      rfl
  rw [runUnits_same fuel same]

/-- Answer the open calls by ordinal, updating the host cursor. Keep the
normal evaluator for callee evaluation, cell writes and sequencing. -/
def cursor : World where
  σ := Nat
  init := 0
  step := fun _ _ _ i => (.unknown "unexpected primitive", i)
  talk := fun _ i => (.unknown "unexpected request", i)

def reply (answer : Nat → Float) (_ : Nat) : Call cursor
  | .host IntrinsicName.dateNow, .undef, [] => fun s =>
    let i : Nat := s.world.state
    .ok (.num (answer i)) {s with world := {s.world with state := i + 1}}
  | _, _, _ => unknown "unexpected call"

def ready : State cursor :=
  {initialState cursor 2 [] with cells := #[#[], #[⟨none, false⟩], #[⟨none, false⟩]]}

def finished (a b : Float) : State cursor :=
  {ready with
    cells := #[#[], #[⟨some (.num a), false⟩], #[⟨some (.num b), false⟩]]
    world := {state := (2 : Nat), handed := #[]}}

def run (answer : Nat → Float) (units : List LinkedUnit) :=
  DirectCallSchedule.run (reply answer) 7 units ready

theorem ordered (answer : Nat → Float) :
    run answer separated = .ok () (finished (answer 0) (answer 1)) := by rfl

theorem reversed (answer : Nat → Float) :
    run answer separated.reverse = .ok () (finished (answer 1) (answer 0)) := by rfl

/-- Both executions consume two answers. Equal readings can hide the swap. -/
theorem swap_iff (answer : Nat → Float) :
    run answer separated = run answer separated.reverse ↔ answer 0 = answer 1 := by
  rw [ordered, reversed]
  constructor
  · intro h
    have cells := congrArg (fun (s : State cursor) => (s.cellAt left.2).map Binding.value) (Res.ok.inj h).2
    change some (some (Val.num (answer 0))) = some (some (Val.num (answer 1))) at cells
    exact Val.num.inj (Option.some.inj (Option.some.inj cells))
  · intro h
    rw [h]

end ClockBinding

end

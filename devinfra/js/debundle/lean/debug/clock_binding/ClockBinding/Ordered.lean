module

public import ClockBinding.Store
public import EsmSplit.CoreJS.OpenCall

@[expose] public section

namespace ClockBinding

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {w : World} {p q : Program} {display : Display} {n : Nat}
  {rest : List LinkedUnit} {s : State w}

/-- A successful prefix of the actual link, retaining the exact residual
schedule and the complete state. Capturing keeps the free names of each unit. -/
def Reached (p : Program) (display : Display) (n : Nat) (rest : List LinkedUnit)
    (s : State w) : Prop :=
  ∃ linked : CheckedLink p w display, ∃ pre,
    linked.ready.region = 0 ∧ executableUnits linked = pre ++ rest ∧
    runUnits (n + 4) pre linked.ready = .ok () s

theorem Reached.transfer (h : Reached p display n rest s) (links : OrderedLinks p q) :
    Reached q display n rest s := by
  obtain ⟨pair, ready, _, _, same, _⟩ := links
  obtain ⟨linked, pre, root, cut, reached⟩ := h
  have eq := linked.equation.symm.trans (link_from_probe pair.before w display)
  simp only [Res.ok.injEq] at eq
  rw [executableUnits, eq.1, OrderedRegion.sameUnits_capture same] at cut
  rw [eq.2, ready] at root reached
  exact ⟨pair.after.forWorld w display, pre, root, cut, reached⟩

/-- No hypothesis on the residual result. In particular a throw or unknown
preserves its value or reason and its entire state. -/
theorem Reached.run (h : Reached p display n rest s) :
    runProgram w display (n + 4) p = runUnits (n + 4) rest s := by
  obtain ⟨linked, pre, root, cut, reached⟩ := h
  simp only [runProgram, M.bind_apply, linked.equation]
  rw [runUnits_filter_inert (n + 3) _ _ root, ← runUnits_same _ (captured _),
    ← executableUnits, cut, runUnits_append, M.bind_apply, reached]

theorem Reached.advance {u : LinkedUnit} {t : State w}
    (h : Reached p display n (u :: rest) s) (step : unitStep (n + 4) u s = .ok .normal t) :
    Reached p display n rest t := by
  obtain ⟨linked, pre, root, cut, reached⟩ := h
  refine ⟨linked, pre ++ [u], root, by simp [cut], ?_⟩
  rw [runUnits_append, M.bind_apply, reached]
  exact (runUnits_cons_apply _ u [] s).trans (by rw [step]; rfl)

/-- A reached clock consumes one service reply in both linked programs.
The result is another reached cut, so the rule applies again after any
successful intervening units. No answer or normal result is postulated
at a later site. -/
theorem indexedClock (links : OrderedLinks p q) (cfg : Startup.Config) (contract : HostPremises)
    (services : ECMAScriptStartup.Services Nat) (answer : Nat → Float)
    (indexed : ∀ i, services.clock i = some (answer i, i + 1))
    {s : State (contract.specialize (Startup.worldWith cfg services))}
    {env : Env} {id : Nat} {x : Name} {a : Addr}
    (hit : Reached p display n ((id, .decl .const x now, env) :: rest) s)
    (target : env.vars.lookup x = some a) (fresh : s.cellAt a = some ⟨none, false⟩)
    (reads : Reads {s with region := id + 1})
    (declined : Startup.startFunction cfg message s.world.state.toWindow = none) :
    let i := s.world.state.input
    let next := stored s a (answer i)
      {s.world.state with input := i + 1, calls := s.world.state.calls.push "Date.now"}
    Reached q display n ((id, .decl .const x now, env) :: rest) s ∧
    readVar env x next = .ok (.num (answer i)) next ∧
    Reached p display n rest next ∧ Reached q display n rest next ∧
    runProgram (contract.specialize (Startup.worldWith cfg services)) display (n + 4) p = runUnits (n + 4) rest next ∧
    runProgram (contract.specialize (Startup.worldWith cfg services)) display (n + 4) q = runUnits (n + 4) rest next := by
  have reply := Startup.talk_dateNow cfg services (.host "Date") s.world.state declined (indexed _)
  obtain ⟨step, read⟩ := store n target fresh reads reply
  have matched := hit.transfer links
  have original := hit.advance step
  have moved := matched.advance step
  exact ⟨matched, read, original, moved, original.run, moved.run⟩

end ClockBinding

end

module

public import EsmSplit.CoreJS.Schedule
public import EsmSplit.CoreJS.Runtime.Web.Startup

@[expose] public section

namespace ClockBinding

open CoreJS

def now : Expr := .callMethod (.prim (.globalRef "Date") []) (.str "now") []

def message : Told := .host IntrinsicName.dateNow (.host "Date") [] false

variable {w : World}

/-- Pointwise evidence at this particular call, not a promise of stability. -/
structure Live (s : State w) : Prop where
  binding : readObservedRef (.binding "Date") s = .ok (.host "Date") s
  member : hostMember "Date" "now" s = .ok (.host IntrinsicName.dateNow) s
  route : hostAnswers s IntrinsicName.dateNow (.host "Date") [] = false

theorem evaluate (env : Env) (n : Nat) {s : State w} (live : Live s)
    {ms : Float} {next : w.σ} (answer : w.talk message s.world.state = (.done (.prim (.num ms)), next)) :
    evalExpr (n + 3) env now s = .ok (.num ms) {s with world := {s.world with state := next}} := by
  change ((readObservedRef (.binding "Date") >>= fun base =>
    getProp (callFn (n+2)) base (.str "now") >>= fun callee =>
      callFn (n+2) callee base []) : M w Val) s = _
  simp only [M.bind_apply, live.binding]
  change ((hostMember "Date" "now" >>= fun callee =>
    callFn (n+2) callee (.host "Date") []) : M w Val) s = _
  simp only [M.bind_apply, live.member]
  change hostInvoke (fun run => run) (converse (n+1)) IntrinsicName.dateNow (.host "Date") [] s = _
  simp only [hostInvoke, show CollectionCall.local? IntrinsicName.dateNow (.host "Date") [] = none from rfl,
    show (IntrinsicName.dateNow == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (IntrinsicName.dateNow == Object.hasOwnHandle) = false from rfl,
    M.bind_apply, getState, live.route, State.programGenerator, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
  change converse (n+1) hostCode [] message s = _
  simp only [converse, conversationStep, M.bind_apply, talk, answer]
  rfl

def seedEnv : Env := ⟨[("seed", ⟨1, 0⟩)], .undef, none⟩

def seed : LinkedUnit := (0, .decl .const "seed" now, seedEnv)

def before (s : State w) : State w :=
  {s with cells := #[#[], #[⟨none, false⟩]]}

def after (s : State w) (ms : Float) (next : w.σ) : State w :=
  {s with
    region := 0, cells := #[#[], #[⟨some (.num ms), false⟩]],
    world := {s.world with state := next}}

/-- Consume exactly the current indexed reply. The following units start
with the initialized cell and all other Window state, including pending frames. -/
theorem continueWithSeed (cfg : Startup.Config) (services : ECMAScriptStartup.Services Nat)
    (answer : Nat → Float) (s : State (Startup.worldWith cfg services))
    (n : Nat) (rest : List LinkedUnit)
    (live : Live {(before s) with region := 1})
    (declined : Startup.startFunction cfg message s.world.state.toWindow = none)
    (indexed : services.clock s.world.state.input =
      some (answer s.world.state.input, s.world.state.input + 1)) :
    runUnits (n + 4) (seed :: rest) (before s) =
      runUnits (n + 4) rest (after s (answer s.world.state.input)
        {s.world.state with
          input := s.world.state.input + 1,
          calls := s.world.state.calls.push "Date.now"}) := by
  have step := evaluate seedEnv n live
    (Startup.talk_dateNow cfg services (.host "Date") s.world.state declined indexed)
  rw [runUnits_cons_apply]
  have unit : unitStep (n + 4) seed (before s) = .ok .normal
      (after s (answer s.world.state.input)
        {s.world.state with
          input := s.world.state.input + 1,
          calls := s.world.state.calls.push "Date.now"}) := by
    change ((evalExpr (n + 3) seedEnv now >>= fun value => do
      initVar seedEnv "seed" value
      pure Flow.normal) >>= fun flow => do
        modifyState fun t => {t with region := 0}
        pure flow) {(before s) with region := 1} = _
    simp only [M.bind_apply, step]
    rfl
  rw [unit]

end ClockBinding

end

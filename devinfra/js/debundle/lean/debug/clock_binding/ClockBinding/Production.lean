module

public import EsmSplit.CoreJS.Schedule
public import EsmSplit.CoreJS.StableIntrinsic
public import EsmSplit.CoreJS.Runtime.Web.Startup

@[expose] public section

namespace ClockBinding

open CoreJS

def now : Expr := .callMethod (.prim (.globalRef "Date") []) (.str "now") []

def message : Told := .host IntrinsicName.dateNow (.host "Date") [] false

variable {w : World}

/-- Own descriptors have to come from the caller at this state. CoreJS
host values alone do not distinguish a getter from a data property. -/
abbrev Own (w : World) := State w → HostRef → Option Property

def checkedRead (desc : Option Property) (expected : String) (read : M w Val) (s : State w) :
    Option (Res w Val) :=
  match desc with
  | some (.data (.host id) true false true) => if id = expected then some (read s) else none
  | _ => none

theorem checkedRead_iff (d : Option Property) (id : String) (read : M w Val) (s : State w) :
    checkedRead d id read s = some (.ok (.host id) s) ↔
    d = some (.data (.host id) true false true) ∧ read s = .ok (.host id) s := by
  unfold checkedRead
  split
  · split <;> simp_all
  · rename_i other
    constructor
    · intro h; contradiction
    · rintro ⟨rfl, _⟩
      exact False.elim (other id rfl)

/-- Both actual evaluations must agree with the own descriptors and
preserve state. Missing evidence and replacements cannot justify a call. -/
structure Live (own : Own w) (s : State w) : Prop where
  binding : checkedRead (own s (.binding "Date")) "Date" (readObservedRef (.binding "Date")) s =
    some (.ok (.host "Date") s)
  member : checkedRead (own s (.property "Date" "now")) IntrinsicName.dateNow (hostMember "Date" "now") s =
    some (.ok (.host IntrinsicName.dateNow) s)
  route : hostAnswers s IntrinsicName.dateNow (.host "Date") [] = false

/-- What evaluation uses. These equations say nothing about the descriptors
that produced the values. -/
structure Reads (s : State w) : Prop where
  binding : readObservedRef (.binding "Date") s = .ok (.host "Date") s
  member : hostMember "Date" "now" s = .ok (.host IntrinsicName.dateNow) s
  route : hostAnswers s IntrinsicName.dateNow (.host "Date") [] = false

theorem Live.reads {own : Own w} {s : State w} (live : Live own s) : Reads s :=
  ⟨((checkedRead_iff ..).mp live.binding).2, ((checkedRead_iff ..).mp live.member).2, live.route⟩

theorem contractReads (h : HostPremises.ecmascript.Satisfied w) (s : State w)
    (route : hostAnswers s IntrinsicName.dateNow (.host "Date") [] = false) : Reads s := by
  have binding := h.2.1 (.binding "Date") (.identity "Date") (by rfl)
  have member := h.2.1 (.property "Date" "now") (.identity IntrinsicName.dateNow) (by rfl)
  refine ⟨congrFun (binding.readObservedRef_eq_pure (by rfl)) s, ?_, route⟩
  have read := member.readObservedRef_eq_pure (by rfl)
  by_cases obs : observedHostProperty "Date" "now" = true
  · simp only [hostMember, obs, ↓reduceIte, read]
    rfl
  rw [hostMember, ite_eq_right obs]
  change readHostMember "Date" "now" s = _
  have err : errorOwnString "Date" (.str "now") s = .ok none s := by
    unfold errorOwnString
    cases w.errorInstance "Date" s.world.state <;> rfl
  simp only [readHostMember, M.bind_apply, err, read]
  rfl

theorem evaluate (env : Env) (n : Nat) {s : State w} (reads : Reads s)
    {ms : Float} {next : w.σ} (answer : w.talk message s.world.state = (.done (.prim (.num ms)), next)) :
    evalExpr (n + 3) env now s = .ok (.num ms) {s with world := {s.world with state := next}} := by
  change ((readObservedRef (.binding "Date") >>= fun base =>
    getProp (callFn (n+2)) base (.str "now") >>= fun callee =>
      callFn (n+2) callee base []) : M w Val) s = _
  simp only [M.bind_apply, reads.binding]
  change ((hostMember "Date" "now" >>= fun callee =>
    callFn (n+2) callee (.host "Date") []) : M w Val) s = _
  simp only [M.bind_apply, reads.member]
  change hostInvoke (fun run => run) (converse (n+1)) IntrinsicName.dateNow (.host "Date") [] s = _
  simp only [hostInvoke, show CollectionCall.local? IntrinsicName.dateNow (.host "Date") [] = none from rfl,
    show (IntrinsicName.dateNow == Object.getOwnPropertyDescriptorsHandle) = false from rfl,
    show (IntrinsicName.dateNow == Object.hasOwnHandle) = false from rfl,
    M.bind_apply, getState, reads.route, State.programGenerator, Bool.false_and, Bool.false_eq_true, ↓reduceIte]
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
    {own : Own (Startup.worldWith cfg services)}
    (live : Live own {(before s) with region := 1})
    (declined : Startup.startFunction cfg message s.world.state.toWindow = none)
    (indexed : services.clock s.world.state.input =
      some (answer s.world.state.input, s.world.state.input + 1)) :
    runUnits (n + 4) (seed :: rest) (before s) =
      runUnits (n + 4) rest (after s (answer s.world.state.input)
        {s.world.state with
          input := s.world.state.input + 1,
          calls := s.world.state.calls.push "Date.now"}) := by
  have step := evaluate seedEnv n live.reads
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

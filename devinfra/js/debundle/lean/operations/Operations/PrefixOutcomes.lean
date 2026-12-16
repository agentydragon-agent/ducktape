module

public import Operations.ExchangeCut
public import Operations.IntrinsicMove

@[expose] public section

namespace EsmSplit.Approaches.Operations.PrefixOutcomes

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink

variable {p q : Program} {w : World} {d : Display} {n : Nat}

/-- Reverse the same proof; no second exchange search or target run. -/
def reverse (cut : ExchangeCut.Checked p q) : ExchangeCut.Checked q p where
  pair := ⟨cut.pair.after, cut.pair.before⟩
  ready := cut.ready.symm
  left := cut.right
  right := cut.left
  tail := cut.tail
  source := cut.target
  target := cut.source
  runs := by
    change ExactProjectedSwap.EqualRuns cut.pair.after.ready cut.right cut.left
    rw [← cut.ready]
    exact fun world display fuel => (cut.runs world display fuel).symm

theorem reaches_iff (cut : ExchangeCut.Checked p q) {id : Nat} {c : OpenCall w} {s : State w}
    (left : id ∉ cut.left.map LinkedUnit.id) (right : id ∉ cut.right.map LinkedUnit.id) :
    Reaches p d callFn n id c s ↔ Reaches q d callFn n id c s :=
  ⟨cut.reaches left, (reverse cut).reaches right⟩

/-- Execute the real captured prefix. Only successful steps can construct
the cursor, including the first request's operand cells. -/
def advance (p : Program) (w : World) (d : Display) (n : Nat) :
    (count : Nat) → (units : List LinkedUnit) → (s : State w) →
    AfterPrefix p d callFn n units s →
    Except String (Σ next : State w, PLift (AfterPrefix p d callFn n (units.drop count) next))
  | 0, _, s, before => .ok ⟨s, ⟨before⟩⟩
  | _ + 1, [], _, _ => .error "prefix exceeds schedule"
  | count + 1, u :: rest, s, before =>
    match ran : DirectCallSchedule.run callFn (n + 4) [u] s with
    | .ok () next => advance p w d n count rest next (before.runUnit ran)
    | _ => .error "prefix did not finish"

open MachineSites

/-- The checked exchange precedes both direct lexical calls. Their prefixes
run in the original linked scopes, with every intervening effect included. -/
def locateCall (cut : ExchangeCut.Checked p q) (w : World) (d : Display) (n count : Nat) :
    Except String { c : Cut w n .lexical // IntrinsicMove.Transfer p q d c } := do
  let l := cut.pair.before.forWorld w d
  let r := cut.pair.after.forWorld w d
  let .isTrue root := (inferInstance : Decidable (l.ready.region = 0)) | throw "not at root"
  let initial : l.ready = r.ready := congrArg (linkState w d) cut.ready
  IntrinsicMove.locateWith l r ⟨initial, root⟩ (fun us vs => do
    let some ⟨same⟩ := MachineExchange.checkStatic? us vs | throw "unsupported machine prefix"
    return ⟨same w (n+7)⟩) count

/-- Both programs reach the same request and retain equal continuations for
every reply. A denial throws at the guard, before registration. A grant
hands out the actual callback and completes including the job drain. -/
def Located (cut : ExchangeCut.Checked p q) (d : Display) (count : Nat)
    (site : Cut w n .lexical) : Prop :=
  ∃ h, locateCall cut w d n count = .ok ⟨site, h⟩

def Branch (p q : Program) (w : World) (d : Display) (n : Nat) (allow : Bool) : Prop :=
  ∃ (cut : ExchangeCut.Checked p q) (count : Nat) (first : Cut w n .lexical) (guard second : LinkedUnit) (rest : List LinkedUnit) (next : State w),
    Located cut d count first ∧ IntrinsicMove.Transfer p q d first ∧ first.rest = guard :: second :: rest ∧
    first.callee = .host "ask" ∧ first.argument = .bool true ∧
    first.production = .ok (.bool allow) next ∧
    let start := first.after (.bool allow) next
    if allow then
      ∃ (mid : State w) (site : Cut w n .lexical) (a : Addr) (o : Obj) (final : State w),
        Machine.runUnits true (n+15) [guard] start = .ok () mid ∧
        Located cut d (count+2) site ∧ IntrinsicMove.Transfer p q d site ∧ site.callee = .host "register" ∧ site.argument = .obj a ∧
        hostFallback site.atCall "register" a ∧
        (∃ slot handed, toW (.obj a) site.atCall = .ok (.handle slot) handed ∧
          CallbackHandle.Holds handed slot a o) ∧
        Machine.runProgram true w d (n+15) p = .ok () final ∧
        Machine.runProgram true w d (n+15) q = .ok () final
    else
      ∃ final, Machine.runUnits true (n+15) [guard] start = .throw (.str "denied") final ∧
        Machine.runProgram true w d (n+15) p = .throw (.str "denied") final ∧
        Machine.runProgram true w d (n+15) q = .throw (.str "denied") final

theorem ends {site : Cut w n .lexical} {guard : LinkedUnit} {rest : List LinkedUnit}
    {next final : State w} (hit : MachineSites.Reached p d site) (shape : site.rest = guard :: rest)
    (answer : site.production = .ok (.bool false) next)
    (denied : Machine.runUnits true (n+15) [guard] (site.after (.bool false) next) =
      .throw (.str "denied") final) :
    Machine.runProgram true w d (n+15) p = .throw (.str "denied") final := by
  rw [hit.program, answer, Cut.resume, shape, show guard :: rest = [guard] ++ rest from rfl,
    MachineExchange.append, M.bind_apply, denied]
  rfl

def checkBranch (cut : ExchangeCut.Checked p q) (w : World) (d : Display) (n count : Nat)
    (allow : Bool) : Except String (PLift (Branch p q w d n allow)) := do
  match firstAt : locateCall cut w d n count with
  | .error why => throw why
  | .ok ⟨first, hit⟩ =>
    let ⟨ask⟩ ← first.expect (.host "ask") (.bool true)
    match shape : first.rest with
    | guard :: second :: rest =>
      match answer : first.production with
      | .ok (.bool b) next =>
        let .isTrue answers := (inferInstance : Decidable (b = allow)) | throw "unexpected earlier reply"
        have reply : first.production = .ok (.bool allow) next := by rw [← answers]; exact answer
        let start := first.after (.bool allow) next
        match ran : Machine.runUnits true (n+15) [guard] start with
        | .ok () mid =>
          let .isTrue grant := (inferInstance : Decidable (allow = true))
            | throw "denial did not throw before registration"
          match laterAt : locateCall cut w d n (count+2) with
          | .error why => throw why
          | .ok ⟨site, reached⟩ =>
            let .isTrue callee := (inferInstance : Decidable (site.callee = .host "register"))
              | throw "changed registration"
            match argument : site.argument with
            | .obj a =>
              let .isTrue route := (inferInstance : Decidable (hostFallback site.atCall "register" a = true))
                | throw "not host dispatch"
              match allocated : site.atCall.objAt a with
              | some o =>
                match done : Machine.runProgram true w d (n+15) p with
                | .ok () final =>
                  return ⟨by
                    refine ⟨cut, count, first, guard, second, rest, next, ⟨hit, firstAt⟩, hit, shape, ask.1, ask.2, reply, ?_⟩
                    dsimp only
                    rw [ite_eq_left grant]
                    exact ⟨mid, site, a, o, final, ran, ⟨reached, laterAt⟩, reached, callee, argument, route,
                      CallbackHandle.handoff allocated, done, reached.production.symm.trans done⟩⟩
                | _ => throw "registration did not complete"
              | none => throw "missing callback"
            | _ => throw "missing handle"
        | .throw (.str "denied") final =>
          let .isTrue denied := (inferInstance : Decidable (allow = false))
            | throw "grant did not reach registration"
          return ⟨by
            refine ⟨cut, count, first, guard, second, rest, next, ⟨hit, firstAt⟩, hit, shape, ask.1, ask.2, reply, ?_⟩
            clear answers
            subst allow
            have done := ends hit.source shape reply ran
            exact ⟨final, ran, done, hit.production.symm.trans done⟩⟩
        | _ => throw "denial did not throw before registration"
      | _ => throw "earlier call did not return a Boolean"
    | _ => throw "missing two-call sequence"

/-- Both alternatives are mandatory, and use the same linked programs,
display, bound and first request position. -/
def check (cut : ExchangeCut.Checked p q) (world : Bool → World) (d : Display) (n count : Nat) :
    Except String (PLift (∀ b, Branch p q (world b) d n b)) := do
  let ⟨yes⟩ ← checkBranch cut (world true) d n count true
  let ⟨no⟩ ← checkBranch cut (world false) d n count false
  return ⟨fun b => by cases b; exact no; exact yes⟩

theorem installed {state : GraphState} {actual : Except String Program}
    {output : Program}
    (readback : state.CertifiedOutput actual output)
    {world : Bool → World}
    (evidence : ∀ b, Branch state.installed state.layout.installed (world b) state.startupDisplay n b) :
    ∀ b, Branch state.installed output (world b) state.startupDisplay n b := by
  rw [readback.target]
  exact evidence

end EsmSplit.Approaches.Operations.PrefixOutcomes

end

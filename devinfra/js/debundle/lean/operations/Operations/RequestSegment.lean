module

public import Operations.MachineCallBoundary
public import EsmSplit.CoreJS.InteractivePath

@[expose] public section

namespace EsmSplit.Approaches.Operations.RequestSegment

open CoreJS CoreJS.LinkedBehavior CoreJS.Machine
open EsmSplit.Approaches.Operations.MachineCallBoundary

structure Cut (fuel : Nat) (rows : List LinkedUnit) (s : State w) where
  event : CoreJS.InteractivePath.Event
  state : State w
  dispatch : M w Val
  rest : List LinkedUnit
  resume : M w Val → M w Unit
  run : Machine.runUnits fuel rows s =
    (resume dispatch >>= fun _ => Machine.runUnits fuel rest) state

inductive View (fuel : Nat) (rows : List LinkedUnit) (s : State w) where
  | ended (result : Res w Unit) (ran : Machine.runUnits fuel rows s = result)
  | ask (cut : Cut fuel rows s)

inductive Target (w : World) where
  | call (a : Request w)
  | read (a : ReadRequest w)

def Target.config : Target w → Config
  | .call a => a.config
  | .read a => a.config

def Target.site : Target w → ReplySite w
  | .call a => a.site
  | .read a => a.site

def Target.spare : Target w → Nat
  | .call a => a.spare
  | .read a => a.spare

def Target.dispatch : Target w → M w Val
  | .call a => a.dispatch
  | .read a => a.dispatch

def Target.event : Target w → CoreJS.InteractivePath.Event
  | .call a => .call a.callee .undef a.args
  | .read a => .get a.receiver (.str a.key)

abbrev Hit (a : Target w) := StepsTo (a.spare+4) a.config a.site.state

def recognize (fuel : Nat) (c : Config) (s : State w) : Option {a : Target w // Hit a fuel c s} := do
  if let some ⟨a, hit⟩ := boundary fuel c s then return ⟨.call a, hit⟩
  let ⟨a, hit⟩ ← readBoundary fuel c s
  return ⟨.read a, hit⟩

/-- Never step past a selected request if the current cut cannot resume it. -/
def short : Nat → Config → Bool
  | n, (.ret (.vals _), [.callArgs _ .undef, .declStmt _ .const _])
  | n, (.ret (.val (.str (.text _))), [.getKey _, .declStmt _ .const _]) => n < 4
  | _, _ => false

def Target.bindReply (a : Target w) (reply : M w Val) : M w Unit := do
  let v ← reply
  initVar a.site.env a.site.dest v
  modifyState fun t => {t with region := 0}

theorem Target.initializer {a : Target w} {fuel env dest rhs} {s : State w}
    (hit : Hit a fuel (.stmt env (.decl .const dest rhs), []) s) :
    Machine.execStmt fuel env (.decl .const dest rhs) s =
      (a.dispatch >>= fun v => initVar a.site.env a.site.dest v >>= fun _ => pure .normal) a.site.state := by
  cases a with
  | read a => exact a.initializer hit
  | call a =>
    apply StepsTo.finishDecl hit _ rfl
    change a.config.stop? = (none : Option (M w Ret))
    unfold Request.config
    cases a.args with
    | nil => rfl
    | cons _ rest => cases rest <;> rfl

/-- Stop at the selected initializer, without interpreting any suffix after a failed lookup. -/
def inspect (fuel : Nat) (rows : List LinkedUnit) (s : State w) (skip : Nat) :
    Except String (View fuel rows s) := do
  let pre := rows.take skip
  match shape : rows.drop skip with
  | (id, .decl .const dest rhs, env) :: rest =>
    unless (rhs matches .call _ _ | .get _ (.str (.text _))) do throw "unsupported interaction site"
    have split := (List.take_append_drop skip rows).symm.trans (congrArg (pre ++ ·) shape)
    have prefixRun : Machine.runUnits fuel rows s = (Machine.runUnits fuel pre s).bindM
        (fun _ => Machine.runUnits fuel ((id, .decl .const dest rhs, env) :: rest)) := by
      rw [split, MachineExchange.append, M.bind_result]
    match ran : Machine.runUnits fuel pre s with
    | .ok () prior =>
      let entered := {prior with region := id+1}
      have unit : Machine.runUnits fuel rows s = (Machine.execStmt fuel env (.decl .const dest rhs) entered).bindM
          (fun _ t => Machine.runUnits fuel rest {t with region := 0}) := by
        rw [prefixRun, ran]
        simp only [Res.bindM, Machine.runUnits, inRegion_result, M.bind_apply]
        cases Machine.execStmt fuel env (.decl .const dest rhs) entered <;> rfl
      match ← searchWith recognize short fuel (.stmt env (.decl .const dest rhs), []) entered with
      | .found ⟨a, hit⟩ =>
        return .ask ⟨a.event, a.site.state, a.dispatch, rest, a.bindReply, by
          rw [unit, a.initializer hit]
          simp only [Target.bindReply, M.bind_apply, modifyState, Res.bindM]
          cases a.dispatch a.site.state with
          | ok v t => simp only; cases initVar a.site.env a.site.dest v t <;> rfl
          | _ => rfl⟩
      | .ended why result stopped =>
        have exec : Machine.execStmt fuel env (.decl .const dest rhs) entered = result.bindM (fun r => r.flow?) := by
          rw [Machine.execStmt, M.bind_result, stopped]
        match actual : result with
        | .ok _ _ => throw why
        | .throw v t => return .ended (.throw v t) (by rw [unit, exec, actual]; rfl)
        | .unknown why t => return .ended (.unknown why t) (by rw [unit, exec, actual]; rfl)
        | .fuel => return .ended .fuel (by rw [unit, exec, actual]; rfl)
        | .violated p => return .ended (.violated p) (by rw [unit, exec, actual]; rfl)
    | .throw v t => return .ended (.throw v t) (by rw [prefixRun, ran]; rfl)
    | .unknown why t => return .ended (.unknown why t) (by rw [prefixRun, ran]; rfl)
    | .fuel => return .ended .fuel (by rw [prefixRun, ran]; rfl)
    | .violated p => return .ended (.violated p) (by rw [prefixRun, ran]; rfl)
  | _ => throw "missing or unsupported interaction site"

end EsmSplit.Approaches.Operations.RequestSegment

end

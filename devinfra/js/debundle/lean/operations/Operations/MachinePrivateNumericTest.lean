module

import Operations.MachinePrivateNumeric
import EsmSplit.CoreJS.PrivateChain

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations
open MachinePrivate

private instance : DecidableEq World.probe.σ := inferInstanceAs (DecidableEq Unit)

private def exampleProgram (first : Stmt) (arg : Expr) (last : Name) : Program :=
  Program.single [
    .funDecl (.mk (.fixed "id") .normal false ["x"] [.ret (.var "x")]),
    first, .decl .const "result" (.call (.var "id") [arg]), .throw (.var last)]

private def hiddenSuffix : IO Unit := do
  let p := exampleProgram (.decl .const "hidden" (.bool false)) (.num 2) "hidden"
  let link ← IO.ofExcept (checkLink p)
  let a ← IO.ofExcept (request link 19 1)
  let .bindResult env x := a.call.site.use | throw (IO.userError "discarded result")
  let some hidden := env.vars.lookup "hidden" | throw (IO.userError "missing private binding")
  let some result := env.vars.lookup x | throw (IO.userError "missing result")
  if (describe hidden result a.call.rest).isSome then
    throw (IO.userError "accepted a private suffix read")
  let .throw (.bool false) _ := Machine.runProgram World.probe [] 21 p
    | throw (IO.userError "private suffix did not expose the hidden value")

private def paired (second : Float) : IO Unit := do
  let p := exampleProgram (.decl .const "hidden" (.bool false)) (.num 2) "result"
  let q := exampleProgram (.decl .const "hidden" (.bool true)) (.binary .add (.num 1) (.num second)) "result"
  let layouts ← IO.ofExcept (checkProbePair p q)
  let l ← IO.ofExcept (request layouts.before 19 1)
  let r ← IO.ofExcept (request layouts.after 19 1)
  let .bindResult env _ := l.call.site.use | throw (IO.userError "discarded numeric result")
  let some hidden := env.vars.lookup "hidden" | throw (IO.userError "missing private binding")
  let a ← IO.ofExcept (ending (n := 6) l hidden)
  let b ← IO.ofExcept (ending (n := 6) r hidden)
  unless (MachinePrivate.compare a b hidden (.bool true)).isOk == (second == 1) do
    throw (IO.userError "incorrect numeric replay decision at 21 ticks")
  if second == 1 then
    let some e := HoistedFunctionLink.PrivatePrefix.check layouts.before layouts.after .numeric
      | throw (IO.userError "numeric prefix rejected")
    unless e.cell == hidden && (HoistedFunctionLink.PrivateChain.check e layouts World.probe []).isSome do
      throw (IO.userError "numeric pair failed private chain eligibility")
    -- Eligibility is independent of the four ticks spent computing the sum.
    for k in [0, 1, 2, 3, 4, 5, 83] do
      let small ← IO.ofExcept (request layouts.after (k+15) 1)
      let large ← IO.ofExcept (request layouts.before (k+15) 1)
      unless small.call.spare == k+3 && large.call.spare == k+7 && small.call.site.args == [.num 2] do
        throw (IO.userError "wrong reached budgets or numeric argument")
      let matched := matchReached (n := k+2) (m := k+2) small large hidden (.bool false)
      let .throw (.num 2) _ := beforeJobs World.probe [] (k+17) p | throw (IO.userError "literal lost suffix")
      let .throw (.num 2) t := Machine.runProgram World.probe [] (k+17) p
        | throw (IO.userError "literal lost suffix")
      unless t.cellAt a.result == some ⟨some (.num 2), false⟩ &&
          t.cellAt hidden == some ⟨some (.bool false), false⟩ do
        throw (IO.userError "wrong bindings after throwing the published result")
      match matched with
      | .ok _ =>
        let .throw (.num 2) _ := beforeJobs World.probe [] (k+17) q | throw (IO.userError "sum lost suffix")
        let .throw (.num 2) u := Machine.runProgram World.probe [] (k+17) q
          | throw (IO.userError "sum lost suffix")
        unless k ≥ 4 && (StateMatch.probe (t.assign hidden (.bool true)) u).isSome do
          throw (IO.userError "unexpected match at suffix")
      | .error why =>
        unless why == "one-sided dispatch exhaustion" && k < 4 && (large.reply matches .ok (.num 2) _) do
          throw (IO.userError why)
        let .fuel := beforeJobs World.probe [] (k+17) q | throw (IO.userError "sum did not exhaust")
    let shortLeft ← IO.ofExcept (request layouts.before 15 1)
    let shortRight ← IO.ofExcept (request layouts.after 15 1)
    unless shortLeft.call.spare == 7 && shortRight.call.spare == 3 &&
        l.call.spare == 11 && r.call.spare == 7 do
      throw (IO.userError "unexpected dispatch budgets at 17 or 21 ticks")
    unless shortLeft.state.cellAt hidden == some ⟨some (.bool false), false⟩ &&
        shortRight.state.cellAt hidden == some ⟨some (.bool true), false⟩ do
      throw (IO.userError "wrong private bindings at dispatch")
    let peer ← IO.ofExcept (checkLink (exampleProgram (.decl .const "hidden" (.bool false))
      (.binary .add (.num 1) (.num 1)) "result"))
    let bothShort ← IO.ofExcept (request peer 15 1)
    let _bothFuel ← IO.ofExcept (matchReached (n := 2) (m := 2) shortRight bothShort hidden (.bool false))
    let earlier ← IO.ofExcept (ending (n := 2) shortLeft hidden)
    let _crossBudget ← IO.ofExcept (MachinePrivate.compare earlier b hidden (.bool true))
    let site := shortRight.call.site
    match exhausted : Machine.call shortRight.call.spare site.callee .undef site.args shortRight.state with
    | .fuel =>
      have _program : Machine.runProgram World.probe [] 17 q = .fuel := shortRight.exhausted exhausted
      pure ()
    | _ => throw (IO.userError "sum did not exhaust at 17 ticks")

public def main : IO Unit := do
  paired 1
  paired 2
  hiddenSuffix
  let stopped ← IO.ofExcept (checkLink (exampleProgram (.throw .null) (.num 2) "result"))
  if (request stopped 19 1).isOk then throw (IO.userError "continued after prefix throw")

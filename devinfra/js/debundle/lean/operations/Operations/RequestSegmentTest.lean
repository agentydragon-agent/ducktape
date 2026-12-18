module

import Operations.RequestSegment

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations.RequestSegment

private abbrev host : World where
  σ := List String
  init := []
  step := fun _ _ _ s => (.unknown "unexpected primitive", s)
  talk := fun
    | .host "fail" _ _ false, s => (.throw (.prim (.str "abrupt")), s ++ ["fail"])
    | _, s => (.unknown "unexpected call", s)

private def checkEnded (p : Program) (skip fuel : Nat) (wanted : Res host Unit → Bool) : IO Unit := do
  let link := (← IO.ofExcept (checkLink p)).forWorld host []
  let rows := unitsOf link.linked
  let .ended result _ ← IO.ofExcept (inspect fuel rows link.ready skip) | throw (IO.userError "expected terminal path")
  unless wanted result do throw (IO.userError "wrong terminal outcome")

public def main : IO Unit := do
  let arg := Expr.call (.host "fail") []
  let call := CoreJS.Stmt.decl .const "end" (.call (.host "outer") [arg])
  let failed := fun (r : Res host Unit) =>
    match r with
    | .throw (.str "abrupt") t => t.world.state == ["fail"] && t.region == 1
    | _ => false
  checkEnded (Program.single [call]) 0 100 failed
  checkEnded (Program.single [.decl .const "value" (.get arg (.str "x"))]) 0 100 failed
  checkEnded (Program.single [.expr arg, call]) 1 100 failed
  checkEnded (Program.single [call]) 0 0 (· matches .fuel)
  checkEnded (Program.single [.expr (.call (.host "unknown") []), call]) 1 100 (· matches .unknown _ _)
  let link := (← IO.ofExcept (checkLink (Program.single [.expr arg]))).forWorld host []
  if (inspect 100 (unitsOf link.linked) link.ready 1).isOk then
    throw (IO.userError "accepted a missing request because a different row throws")

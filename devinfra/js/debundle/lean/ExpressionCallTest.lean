module

import EsmSplit.CoreJS.Machine

public section

open CoreJS

private def setup (abrupt : Bool) : List (Nat × Stmt) :=
  [(0, .decl .let_ "live" (.bool false)),
   (1, .funDecl (.mk (.fixed "read") .normal false []
     [.expr (.assign (.var "live") (.bool true)), .ret (.num 7)])),
   (2, .funDecl (.mk (.fixed "other") .normal false [] [.ret (.num 7)])),
   (3, .funDecl (.mk (.fixed "register") .normal false ["f"]
     [if abrupt then .throw (.call (.var "f") []) else .ret (.call (.var "f") [])]))]

private def tailUnits : List (Nat × Stmt) :=
  [(4, .expr (.call (.var "register") [.var "read"])), (5, .throw (.var "live"))]

private def splitProgram (callback : Name) (abrupt : Bool) : Program :=
  let names := [("live", "live"), ("register", "register")]
  ⟨"entry", [
    ⟨"provider", [], setup abrupt, names ++ [("read", "read"), ("other", "other")]⟩,
    ⟨"entry", [⟨"provider", names ++ [(callback, "read")]⟩], tailUnits, [("live", "live")]⟩]⟩

private def checkRegistration (p : Program) (abrupt wrote : Bool) : IO Unit := do
  let .ok linked ready := link p (initialState World.probe p.regions []) | throw (IO.userError "link failed")
  let rows := unitsOf linked
  let setupSize := (setup abrupt).length
  let [registration, suffix] := rows.drop setupSize | throw (IO.userError "missing registration or suffix")
  let .ok () atCall := Machine.runUnits 128 (rows.take setupSize) ready | throw (IO.userError "setup failed")
  let .ok (.bool false) _ := readVar suffix.env "live" atCall | throw (IO.userError "unexpected write before call")
  let .fuel := Machine.runUnits 1 [registration] atCall | throw (IO.userError "completed below registration budget")
  let .throw reason s := Machine.runUnits 128 [registration, suffix] atCall | throw (IO.userError "expected a throw")
  let .ok (.bool live) _ := readVar suffix.env "live" s | throw (IO.userError "missing linked live binding")
  unless live == wrote do throw (IO.userError "wrong callback write")
  if abrupt then
    unless reason == .num 7 do throw (IO.userError "registration lost the callback return value")
  else
    unless reason == .bool wrote do throw (IO.userError "suffix did not observe the callback write")

def main : IO Unit := do
  for abrupt in [false, true] do
    let source : Program := ⟨"entry", [⟨"entry", [], setup abrupt ++ tailUnits, [("live", "live")]⟩]⟩
    checkRegistration source abrupt true
    checkRegistration (splitProgram "read" abrupt) abrupt true
    -- Both callbacks return seven, but only the intended import writes live.
    checkRegistration (splitProgram "other" abrupt) abrupt false

end

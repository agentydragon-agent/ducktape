module

import Operations.CommonEntry

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def prog (xs : List (Nat × Stmt)) : Program := ⟨"entry", [⟨"entry",[],xs,[]⟩]⟩

public def main : IO Unit := do
  let idle : Nat × Stmt := (13, .varDecl "x")
  let pause : Nat × Stmt := (41, .expr (.prim (.await .discard) [.var "x"]))
  let p := prog [pause,idle]
  let q := prog [idle,pause]
  let pair ← IO.ofExcept (checkProbePair p q)
  let .error "different first machine transition" := CommonValidator.check pair |
    throw (IO.userError "projected away the original machine start")
  let .unknown .. := beforeJobs World.probe [] 1 p | throw (IO.userError "expected original pause")
  let .fuel := beforeJobs World.probe [] 1 q | throw (IO.userError "expected one-tick exhaustion")

  let stop : Nat × Stmt := (29, .throw (.num 7))
  let pair ← IO.ofExcept (checkProbePair (prog [stop,idle]) (prog [idle,stop]))
  let cert ← IO.ofExcept (CommonValidator.check pair)
  have _all := (cert.exactLayout []).allOutcomes
  have _one := cert.checkpoint World.probe [] 1
  for x in [prog [stop,idle],prog [idle,stop]] do
    let .throw (.num 7) s := beforeJobs World.probe [] 128 x | throw (IO.userError "lost throw")
    unless s.region == 30 do throw (IO.userError "lost throw region")

  let other : Nat × Stmt := (7,.varDecl "y")
  let pair ← IO.ofExcept (checkProbePair (prog [idle,other]) (prog [other,idle]))
  discard <| IO.ofExcept (CommonValidator.check pair)
  let .fuel := beforeJobs World.probe [] 0 (prog [idle,other]) | throw (IO.userError "lost nonempty source")

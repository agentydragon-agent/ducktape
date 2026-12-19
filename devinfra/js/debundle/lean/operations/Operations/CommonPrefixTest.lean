module

import Operations.CommonEntry
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def link (rows : List (Nat × String)) :=
  AlignedScalarFixture.decode [("main.mjs", rows.map Prod.fst, String.join (rows.map Prod.snd))]

private def verdict (src dst : List (Nat × String)) (reason : Option String) : IO Unit := do
  let p ← IO.ofExcept (link src)
  let q ← IO.ofExcept (link dst)
  let pair ← IO.ofExcept (checkProbePair p q)
  match CommonValidator.check pair, reason with
  | .ok c, none =>
    have _full := (c.exactLayout []).allOutcomes
    have _zero := c.checkpoint World.probe [] 0
    have _normalBound := c.checkpoint World.probe [] 128
    pure ()
  | .error got, some want => unless got == want do throw (IO.userError s!"expected {want}, got {got}")
  | .error e, none => throw (IO.userError e)
  | .ok _, some e => throw (IO.userError s!"expected {e}")

public def main : IO Unit := do
  let a := (41, "const a = 2;")
  let b := (7, "const b = 3;")
  let stop := (29, "throw 'done';")
  let host := (0, "queueMicrotask(() => 2);")
  verdict [a,b,host,stop] [b,a,host,stop] none
  verdict [host,a,b,stop] [host,b,a,stop] (some "missing source arithmetic budget")
  verdict [host,a,b,stop] [a,host,b,stop] (some "conflicting schedule")
  verdict [host,a,b,stop] [a,host,b,(29,"throw 'changed';")] (some "candidate row mismatch")
  -- An unchanged named call is opaque even when its source callee is unsupported.
  let call := (10, "const x = a();")
  verdict [a,b,call] [b,a,call] none
  verdict [a,call] [a,call] none

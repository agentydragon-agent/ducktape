module

import Operations.AlignedScalarFixture
import Operations.LeadingAllocRows

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def check (x y : String) (ok : Bool) : IO Unit := do
  let p ← IO.ofExcept (AlignedScalarFixture.decode [("main.mjs", [41,7], s!"const a={x};const b={y};")])
  let pair ← IO.ofExcept (checkProbePair p p)
  let [a,b] := unitsOf pair.before.linked | throw (IO.userError "expected two source slots")
  let ready := pair.before.ready
  for (u,v) in [(a,b),(b,a)] do
    let hit := LeadingAllocRows.check? ready u v
    unless hit.isSome == ok do throw (IO.userError s!"unexpected descriptor for {x}, {y}")
    if let some d := hit then
      unless d.left.addr.region == u.id+1 && d.right.addr.region == v.id+1 do
        throw (IO.userError "lost source orientation")
      let .ok () written := setCell d.left.addr (.num 1) ready | throw (IO.userError "write fixture")
      if (LeadingAllocRows.check? written u v).isSome then throw (IO.userError "initialized destination")
      for dirty in [{ready with jobs := #[.microtask .undef]}, {ready with microtaskErrors := #[.undef]}] do
        if (LeadingAllocRows.check? dirty u v).isSome then throw (IO.userError "pending work")
      if (LeadingAllocRows.check? ready (v.id,u.stmt,u.env) v).isSome ||
          (LeadingAllocRows.check? ready (u.id,u.stmt,{u.env with vars := []}) v).isSome then
        throw (IO.userError "accepted wrong occurrence or scope")

public def main : IO Unit := do
  -- A quoted constant computed key is lowered to the same linked string key.
  for (x,y) in [("7","{['id']:11}"),("7","[11]"),("7","{id:11}"),("[7]","11")] do check x y true
  for (x,y) in [("[7]","[11]"),("7","{other:11}"),("7","{[a]:11}"),
      ("7","[new WeakMap([])]"),("7","[a]"),("true","[11]")] do check x y false

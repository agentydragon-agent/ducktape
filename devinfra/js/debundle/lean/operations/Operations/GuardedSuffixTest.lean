module

import Operations.AlignedScalarFixture
import Operations.GuardedSuffix

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarRows

private def program (rows : List (Nat × String)) :=
  AlignedScalarFixture.decode [("main.mjs", rows.map Prod.fst, String.join (rows.map Prod.snd))]

public def main : IO Unit := do
  let a := (41, "const a = 2;")
  let b := (7, "const b = 3;")
  let enqueue := (0, "Promise.resolve(2).then(v => v);")
  let stop := (29, "throw 'done';")
  let p ← IO.ofExcept (program [a,b,enqueue,stop])
  let q ← IO.ofExcept (program [b,a,enqueue,stop])
  let pair ← IO.ofExcept (checkProbePair p q)
  let ⟨aligned⟩ ← IO.ofExcept (check pair)
  let ⟨both⟩ ← IO.ofExcept (GuardedSuffix.checkAligned pair aligned)
  let _ := (exactLayout (ps := []) aligned (fun w _ d n => both.eval w d n)).allOutcomes
  have _ := checkpoint aligned World.probe [] 128 (both.machine _ _ _)
  for actual in [p,q] do
    let .throw (.str "done") s := beforeJobs World.probe [] 128 actual
      | throw (IO.userError "expected throw from identical suffix")
    let [.reaction .fulfill _ _ (.num 2)] := s.jobs.toList
      | throw (IO.userError "throw lost the queued reaction")
    let .fuel := beforeJobs World.probe [] 0 actual | throw (IO.userError "expected low-fuel stop")

  -- An opaque row that is itself unmoved is still inside the prefix if
  -- an inversion follows it. Checking only the crossed rows would miss it.
  let p ← IO.ofExcept (program [enqueue,a,b,stop])
  let q ← IO.ofExcept (program [enqueue,b,a,stop])
  let bad ← IO.ofExcept (checkProbePair p q)
  let ⟨aligned⟩ ← IO.ofExcept (check bad)
  let .error "missing source arithmetic budget" := GuardedSuffix.checkAligned bad aligned |
    throw (IO.userError "accepted opaque row before last inversion")

  let changed ← IO.ofExcept (program [enqueue,b,a,(29, "throw 'changed';")])
  let other ← IO.ofExcept (checkProbePair p changed)
  let .error "candidate row mismatch" := check other
    | throw (IO.userError "changed suffix escaped full row alignment")

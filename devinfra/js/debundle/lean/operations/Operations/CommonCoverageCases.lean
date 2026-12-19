module

public import Operations.AlignedScalarFixture
public import Operations.FixedLayoutContract

public section

namespace EsmSplit.Approaches.Operations.CommonCoverageCases

open CoreJS CoreJS.LinkedBehavior

/-- An acceptance witnesses the checked pair, in both runners at the original bound. -/
structure Certificate (p q : Program) where
  exactLayout : FixedLayout.Exact [] p q
  checkpoint : ∀ w d n, beforeJobs w d n p = beforeJobs w d n q

abbrev Validator := ∀ {p q : Program}, CheckedProbePair p q → Except String (Certificate p q)

inductive Input where
  | hostPrefix | booleans | inert | earlyRead | firstTick | identity | changed
  deriving Repr, BEq

private def Input.nativeRows (c : Input) : Option (List (Nat × String) × List (Nat × String)) :=
  let host := (71, "queueMicrotask(() => 2);")
  let a := (41, "const a = 2;")
  let b := (7, "const b = 3;")
  let stop := (29, "throw 'done';")
  let yes := (41, "const a = true;")
  let no := (7, "const b = false;")
  let idle := (13, "var idle;")
  let read := (7, "export const snapshot = a;")
  match c with
  | .hostPrefix => some ([host,a,b,stop], [host,b,a,stop])
  | .booleans => some ([yes,no,stop], [no,yes,stop])
  | .inert => some ([a,idle,b,stop], [b,a,idle,stop])
  | .earlyRead => some ([a,read,stop], [read,a,stop])
  | .firstTick => none
  | .identity => some ([host,a,b,stop], [host,a,b,stop])
  | .changed => some ([yes,no,stop], [no,yes,(29,"throw 'different';")])

private def link (rows : List (Nat × String)) : Except String Program :=
  AlignedScalarFixture.decode [("main.mjs", rows.map Prod.fst, String.join (rows.map Prod.snd))]

private def exhausted (p : Program) (n : Nat) : IO Unit := do
  let .fuel := beforeJobs World.probe [] n p | throw (IO.userError s!"expected exhaustion at fuel {n}")

/-- The positive cases deliberately include abruptly completing programs. No normal-startup
premise is manufactured. The early reader is a real change of the thrown value at high fuel. -/
private def exercise (c : Input) (visit : ∀ {p q}, CheckedProbePair p q → IO Unit) : IO Unit := do
  let some (left,right) := c.nativeRows | do
    -- Use the linked CoreJS pause directly: native input does not lower top-level await.
    let pause : Nat × Stmt := (9, .expr (.prim (.await .discard) [.var "x"]))
    let pad : Nat × Stmt := (2, .varDecl "x")
    let program := fun rows => (⟨"main.mjs", [⟨"main.mjs", [], rows, []⟩]⟩ : Program)
    let p := program [pause,pad]
    let q := program [pad,pause]
    let pair ← IO.ofExcept (checkProbePair p q)
    unless AlignedScalarRows.source pair == [9,2] && AlignedScalarRows.target pair == [2,9] do
      throw (IO.userError "unexpected pause order")
    exhausted p 0
    exhausted q 0
    let .unknown .. := beforeJobs World.probe [] 1 p | throw (IO.userError "expected stopped await")
    let .fuel := beforeJobs World.probe [] 1 q | throw (IO.userError "expected inert head to exhaust")
    visit pair
  let p ← IO.ofExcept (link left)
  let q ← IO.ofExcept (link right)
  let pair ← IO.ofExcept (checkProbePair p q)
  unless AlignedScalarRows.source pair == left.map Prod.fst &&
      AlignedScalarRows.target pair == right.map Prod.fst do throw (IO.userError "unexpected linked order")
  for prog in [p,q] do
    for n in [0,1] do exhausted prog n
  if c == .booleans || c == .inert || c == .earlyRead then
    let .throw (.str _) _ := beforeJobs World.probe [] 128 p | throw (IO.userError "source missed explicit throw")
    if c == .earlyRead then
      let .throw (.error .reference _) _ := beforeJobs World.probe [] 128 q | throw (IO.userError "read did not hit TDZ")
    else
      let .throw (.str _) _ := beforeJobs World.probe [] 128 q | throw (IO.userError "candidate missed explicit throw")
  visit pair

abbrev Expect := Input → Option String

def full : Expect
  | .inert | .earlyRead | .firstTick => some "conflicting schedule"
  | .changed => some "candidate row mismatch"
  | _ => none

def mixed : Expect
  | .firstTick => some "different first machine transition"
  | .earlyRead => some "active order conflict"
  | .changed => some "candidate row mismatch"
  | _ => none

def common2898 : Expect
  | .hostPrefix => some "missing source arithmetic budget"
  | .booleans | .inert | .earlyRead | .firstTick => some "conflicting schedule"
  | .changed => some "candidate row mismatch"
  | .identity => none

def common077f : Expect
  | .hostPrefix | .booleans | .inert | .identity => none
  | .earlyRead => some "conflicting schedule"
  | .firstTick => some "different first machine transition"
  | .changed => some "candidate row mismatch"

/-- Supply the actual validators and a versioned verdict oracle. Each case is linked only
once; all columns consume that very pair. A replacement common validator can use a new
oracle without changing any input or weakening the two scalar columns. -/
def run (columns : List (String × Validator × Expect)) : IO Unit := do
  for c in [Input.hostPrefix,.booleans,.inert,.earlyRead,.firstTick,.identity,.changed] do
    exercise c fun pair => do
      for (name,validate,expect) in columns do
        match validate pair, expect c with
        | .ok accepted, none =>
          have _all := accepted.exactLayout.allOutcomes
          have _zero := accepted.checkpoint World.probe [] 0
          have _low := accepted.checkpoint World.probe [] 1
          IO.println s!"{repr c} {name}: exact"
        | .error got, some want =>
          unless got == want do throw (IO.userError s!"{repr c} {name}: {got}; expected {want}")
          IO.println s!"{repr c} {name}: {got}"
        | .ok _, some want => throw (IO.userError s!"{repr c} {name}: accepted; expected {want}")
        | .error got, none => throw (IO.userError s!"{repr c} {name}: {got}; expected an exact certificate")

/-- Pin all four expectations while sharing the linked pairs across validator versions. -/
def compareReleases (scalarFull scalarMixed baseline successor : Validator) : IO Unit :=
  run [("b517 full", @scalarFull, full), ("b517 mixed", @scalarMixed, mixed),
    ("2898 common", @baseline, common2898), ("077f common", @successor, common077f)]

end EsmSplit.Approaches.Operations.CommonCoverageCases

end

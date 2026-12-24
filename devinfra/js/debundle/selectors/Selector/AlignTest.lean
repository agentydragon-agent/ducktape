module

import Selector.Align

public section

open Selector.Align

private def check (condition : Bool) (message : String) : IO Unit := do
  unless condition do throw (IO.userError message)

private def sameMatches [BEq σ] (left right : Except String (Array (Match σ))) : Bool :=
  match left, right with
  | .error leftError, .error rightError => leftError == rightError
  | .ok leftMatches, .ok rightMatches =>
    leftMatches.map (·.positions) == rightMatches.map (·.positions) &&
      leftMatches.map (·.state) == rightMatches.map (·.state)
  | _, _ => false

/-- A fresh variable records one subject; another occurrence must agree. -/
private def bind (name : String) (value : Nat) (state : List (String × Nat)) : Option (List (String × Nat)) :=
  match state.lookup name with
  | some old => if old == value then some state else none
  | none => some ((name, value) :: state)

def main : IO Unit := do
  let some result := align bind #[.gap, .item "x", .gap, .item "x"] #[1, 2, 2] [] |
    throw (IO.userError "failed backtracking alignment")
  check (result.positions == #[none, some 1, none, some 2]) "wrong backtracking alignment"
  check (result.state.lookup "x" == some 2) "failed branch leaked its binding"
  check ((align bind #[.item "x"] #[1, 2] []).isNone) "unholed list was not anchored"
  check ((align bind #[.item "x", .gap] #[1, 2] []).isSome) "trailing gap failed"
  check ((align bind #[.gap, .item "x"] #[1, 2] []).isSome) "leading gap failed"
  check ((align bind #[.floating "x"] #[1, 2, 3] []).isSome) "floating item failed"
  let some empty := align bind #[.gap] #[] [] | throw (IO.userError "empty gap failed")
  check (empty.positions == #[none]) "empty gap alignment incorrect"
  let bad : String → Nat → Unit → Except String (Option Unit) := fun _ value _ =>
    if value == 2 then .error "unsupported" else .ok none
  match alignM bad #[.gap, .item "x"] #[1, 2] () with
  | .error "unsupported" => pure ()
  | _ => throw (IO.userError "matching failure was treated as a normal non-match")
  let enumerate : String → Nat → List (String × Nat) → Except String (Option (List (String × Nat))) :=
    fun a b state => .ok (bind a b state)
  let all ← IO.ofExcept (alignAllM enumerate #[.gap, .item "x", .gap] #[1, 2, 1] [] 100 "budget exhausted")
  check (all.map (·.positions) == #[#[none, some 0, none], #[none, some 1, none], #[none, some 2, none]])
    "top-level alignment did not enumerate all distinct sites"
  let indexed ← IO.ofExcept (alignAllIndexedM #[#[], #[0, 1, 2], #[]] enumerate
    #[.gap, .item "x", .gap] #[1, 2, 1] [] 100 "budget exhausted")
  check (indexed.map (·.positions) == all.map (·.positions))
    "indexed top-level enumeration differs from exhaustive enumeration"
  let memoized ← IO.ofExcept (alignAllMemoizedIndexedM #[#[], #[0, 1, 2], #[]] enumerate
    #[.gap, .item "x", .gap] #[1, 2, 1] [] 100 "budget exhausted")
  check (memoized.map (·.positions) == all.map (·.positions) &&
    memoized.map (·.state) == all.map (·.state))
    "memoized top-level enumeration differs from exhaustive enumeration"
  let convergedPattern := #[.gap, .gap, .item "x", .gap]
  let convergedSubject := #[1, 2]
  let convergedAll ← IO.ofExcept (alignAllM enumerate convergedPattern convergedSubject [] 100 "budget exhausted")
  let convergedMemo ← IO.ofExcept (alignAllMemoizedIndexedM #[#[], #[], #[0, 1], #[]]
    enumerate convergedPattern convergedSubject [] 100 "budget exhausted")
  check (convergedMemo.map (·.positions) == convergedAll.map (·.positions) &&
    convergedMemo.map (·.state) == convergedAll.map (·.state))
    "memoized suffix reuse lost converged prefixes"
  for budget in [0:40] do
    let baseline := alignAllIndexedM #[#[], #[], #[0, 1, 2], #[]] enumerate
      convergedPattern convergedSubject [] budget "budget exhausted"
    let memoized := alignAllMemoizedIndexedM #[#[], #[], #[0, 1, 2], #[]] enumerate
      convergedPattern convergedSubject [] budget "budget exhausted"
    check (sameMatches baseline memoized) s!"memoized search changed budget behavior at {budget}"

  -- A final gap is completed in its own state; it does not recurse to an
  -- extra terminal state or consume an extra unit of the shared work budget.
  for budget in [0:5] do
    let baseline := alignAllIndexedM #[#[0], #[]] enumerate #[.item "x", .gap]
      #[1, 2] [] budget "budget exhausted"
    let memoized := alignAllMemoizedIndexedM #[#[0], #[]] enumerate #[.item "x", .gap]
      #[1, 2] [] budget "budget exhausted"
    check (sameMatches baseline memoized) s!"final-gap budget behavior changed at {budget}"

  -- All failing item suffixes converge at the same pattern/cursor/state keys.
  -- Reusing them must charge the complete saved visit count on every hit.
  let reject : String → Nat → Unit → Except String (Option Unit) :=
    fun _ value state => .ok (if value == 0 then some state else none)
  let failingPattern := #[.gap, .gap, .item "x"]
  let failingSubject := Array.replicate 5 1
  let failingIndex := #[#[], #[], Array.range 5]
  for budget in [0:80] do
    let baseline := alignAllIndexedM failingIndex reject failingPattern failingSubject () budget "budget exhausted"
    let memoized := alignAllMemoizedIndexedM failingIndex reject failingPattern failingSubject () budget "budget exhausted"
    check (sameMatches baseline memoized) s!"failure-cache hit changed budget behavior at {budget}"
  let repeated ← IO.ofExcept (alignAllM enumerate #[.item "x", .gap, .item "x"] #[1, 2, 1] [] 100 "budget exhausted")
  check (repeated.size == 1 && repeated[0]!.state.lookup "x" == some 1)
    "alignment branches did not preserve independent identifier mappings"
  match alignAllM enumerate #[.gap, .item "x", .gap] #[1, 2, 1] [] 1 "budget exhausted" with
  | .error "budget exhausted" => pure ()
  | _ => throw (IO.userError "exhausted alignment work budget was ignored")
  let broad ← IO.ofExcept (alignAllM enumerate #[.gap, .item "x", .gap]
    (Array.range 1000) [] 2500 "budget exhausted")
  check (broad.size == 1000) "trailing gap did not enumerate a broad selector in linear work"

end

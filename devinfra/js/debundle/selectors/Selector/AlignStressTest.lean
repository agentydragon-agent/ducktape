module

import Selector.Align

public section

open Selector.Align

private def check (condition : Bool) (message : String) : IO Unit := do
  unless condition do throw (IO.userError message)

private def fingerprint (alignments : Array (Match Unit)) (size : Nat) : Nat := Id.run do
  let mut result := 0
  for alignment in alignments do
    for position in alignment.positions do
      let value := match position with
        | none => size + 1
        | some index => index + 1
      result := (result * 131 + value) % 1000000007
  return result

private def expectedFingerprint (size : Nat) : Option Nat :=
  match size with
  | 16 => some 547522718
  | 28 => some 932226060
  | 40 => some 795583799
  | 52 => some 318468317
  | 64 => some 681375925
  | 72 => some 928270967
  | 80 => some 202451906
  | _ => none

private def run (mode : String) (size : Nat) : IO Unit := do
  let pattern := #[.gap, .gap, .gap, .item "x", .gap]
  let subject := Array.replicate size 0
  let positions := #[#[], #[], #[], Array.range size, #[]]
  let matchItem : String → Nat → Unit → Except String (Option Unit) :=
    fun _ value state => .ok (if value == 0 then some state else none)
  let runBaseline := fun _ => alignAllIndexedM positions matchItem pattern subject () 100000
    "selector top-level alignment budget exhausted"
  let runMemoized := fun _ => alignAllMemoizedIndexedM positions matchItem pattern subject () 100000
    "selector top-level alignment budget exhausted"
  let alignments ← match mode with
    | "baseline" => IO.ofExcept (runBaseline ())
    | "memo" => IO.ofExcept (runMemoized ())
    | "diff" => do
      let baseline ← IO.ofExcept (runBaseline ())
      let memoized ← IO.ofExcept (runMemoized ())
      check (baseline.map (·.positions) == memoized.map (·.positions))
        "memoized stress alignments differ from baseline positions"
      check (baseline.map (·.state) == memoized.map (·.state))
        "memoized stress alignments differ from baseline matcher states"
      pure memoized
    | "budget" => do
      match runBaseline () with
      | .error why =>
        check (why == "selector top-level alignment budget exhausted")
          s!"baseline failed for an unexpected reason: {why}"
      | .ok _ => throw (IO.userError "baseline unexpectedly fit the 100,000-state budget")
      IO.ofExcept (runMemoized ())
    | _ => throw (IO.userError s!"unknown stress mode {mode}")
  let expectedCount := size * (size + 1) * (size + 2) / 6
  check (alignments.size == expectedCount) "stress alignment count changed"
  let identity := fingerprint alignments size
  let some expected := expectedFingerprint size | throw (IO.userError "missing expected stress fingerprint")
  check (identity == expected) "stress alignment output identity changed"
  IO.println s!"{mode} size={size} alignments={alignments.size} fingerprint={identity}"

public def main (args : List String) : IO Unit := do
  match args with
  | [mode, sizeText] =>
    let some size := sizeText.toNat? | throw (IO.userError s!"invalid size {sizeText}")
    run mode size
  | _ => throw (IO.userError "expected mode and subject size")

end

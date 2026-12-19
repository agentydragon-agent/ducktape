module

import Operations.CommonEntry
import Operations.AlignedScalarFixture

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private abbrev SourceRows := List (Nat × String)

-- Separate the compiled phase boundaries for Callgrind. Keep occurrence keys
-- stable when a statement moves; never use a target position as its identity.
private def layouts (n : Nat) (shape : String) : Except String (SourceRows × SourceRows) := do
  let literals := (List.range n).map fun i => (10+3*i, s!"const x{i} = 1;")
  let a := (1, "const a = true;")
  let b := (2, "const b = false;")
  let endRow := (3, "throw 'done';")
  match shape with
  | "reverse" => return (literals, literals.reverse)
  | "prefix" =>
    let fixed := (List.range n).map fun i => (10+3*i, "void 0;")
    return (fixed ++ [a,b], fixed ++ [b,a])
  | "arithmetic" =>
    let op := (4, "const area = 6 * 7;")
    return (literals ++ [op,endRow], op :: literals ++ [endRow])
  | "call" =>
    let pre := [(5, "let calls = 0;"), (6, "function twice() { return 42; }")]
    let call := (7, "const answer = twice();")
    return (pre ++ literals ++ [call,endRow], pre ++ [call] ++ literals ++ [endRow])
  | _ => throw "expected reverse, prefix, arithmetic, or call"

@[noinline] private def decode (rows : SourceRows) :=
  AlignedScalarFixture.decode [("main.mjs", rows.map Prod.fst, String.join (rows.map Prod.snd))]

@[noinline] private def common (pair : CheckedProbePair p q) : Except String Unit := do
  let _ ← CommonValidator.check pair
  return ()

@[noinline] private def scalar (pair : CheckedProbePair p q) : Except String Unit := do
  let _ ← ScalarSchedule.check pair
  return ()

private def exercise (n : Nat) (shape method : String) : IO Unit := do
  let (src,dst) ← IO.ofExcept (layouts n shape)
  let p ← IO.ofExcept (decode src)
  let q ← IO.ofExcept (decode dst)
  let pair ← IO.ofExcept (checkProbePair p q)
  let got ← match method with
    | "common" => pure (common pair)
    | "scalar" => pure (scalar pair)
    | _ => throw (IO.userError "expected common or scalar")
  let mustRefuse := method == "scalar" && (shape == "arithmetic" || shape == "call")
  match got, mustRefuse with
  | .ok (), false | .error "conflicting schedule", true => pure ()
  | .error e, _ => throw (IO.userError s!"{shape}/{method}: {e}")
  | .ok (), true => throw (IO.userError s!"{shape}/{method}: expected conflict")

public def main (args : List String) : IO Unit := do
  if args.isEmpty then
    for shape in ["reverse","prefix","arithmetic","call"] do
      for method in ["common","scalar"] do exercise 4 shape method
    return
  let [size, shape, method] := args | throw (IO.userError "size shape method")
  let some n := size.toNat? | throw (IO.userError "invalid size")
  unless n > 0 do throw (IO.userError "expected at least one peer")
  exercise n shape method

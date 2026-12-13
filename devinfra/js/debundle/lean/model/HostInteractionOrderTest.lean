module

import EsmSplit.CoreJS.Eval

public section

open CoreJS

private inductive HostEvent where
  | read (ref : HostRef)
  | call (name : String) (this : Primitive) (args : List Primitive)
  deriving DecidableEq

private def hostEventWorld : World where
  σ := List HostEvent
  init := []
  step := fun name this args events =>
    if name == IntrinsicName.mathRandom then
      (.ret (.num 0.5), events ++ [.call name this args])
    else
      (.unknown s!"unexpected host function {name}", events)
  talk := fun _ events => (.unknown "unexpected opaque code", events)
  hostRef := fun
    | .property "window" "innerWidth", events =>
      let ref := HostRef.property "window" "innerWidth"
      some (.number 0x3ff0000000000000, events ++ [.read ref])
    | .property IntrinsicName.math "random", events =>
      let ref := HostRef.property IntrinsicName.math "random"
      some (.identity IntrinsicName.mathRandom, events ++ [.read ref])
    | _, _ => none

private def mathRandom : Expr :=
  .callMethod (.host IntrinsicName.math) (.str "random") []

private def interactionStmts : List Stmt :=
  [.expr (.get (.host "window") (.str "innerWidth")), .expr mathRandom, .throw (.str "after host call")]

private def expectedEvents : List HostEvent :=
  [.read (.property "window" "innerWidth"),
    .read (.property IntrinsicName.math "random"),
    .call IntrinsicName.mathRandom .undef []]

private def preservesInteractionOrder : Bool :=
  match execStmts 20 ⟨[], .undef, none⟩ interactionStmts (initialState hostEventWorld 0 []) with
  | .throw value s =>
    decide (value = .str "after host call") &&
      decide ((show List HostEvent from s.world.state) = expectedEvents)
  | _ => false

-- A host-owned value has its own reply stream. Presence is still true
-- after exhaustion; it cannot replace the next missing reply.
private def synthetic : World where
  σ := List Bool
  init := [true, false]
  step := fun _ _ _ s => (.unknown "unexpected call", s)
  talk := fun _ s => (.unknown "unexpected request", s)
  hostInObject := (· == "box")
  hostIn := fun
    | "box", "feature", s => some (true, s)
    | _, _, _ => none
  hostGetValue := fun
    | "box", "feature", reply :: rest => some (.prim (.bool reply), rest)
    | _, _, _ => none

private def finiteReads : Bool := Id.run do
  let env : Env := ⟨[], .undef, none⟩
  let read (owner key : String) := evalExpr (W := synthetic) 20 env (.get (.host owner) (.str (.text key)))
  let present := evalExpr (W := synthetic) 20 env (.hasProp (.str "feature") (.host "box"))
  let .ok (.bool true) a := present (initialState synthetic 0 []) | return false
  let .unknown (.unansweredHostRef (.property "other" "feature")) b := read "other" "feature" a | return false
  let .unknown (.unansweredHostRef (.property "box" "other")) c := read "box" "other" b | return false
  let .ok (.bool true) d := read "box" "feature" c | return false
  let .ok (.bool false) e := read "box" "feature" d | return false
  let .ok (.bool true) f := present e | return false
  let .unknown (.unansweredHostRef (.property "box" "feature")) g := read "box" "feature" f | return false
  return (show List Bool from g.world.state).isEmpty

def main : IO Unit := do
  unless finiteReads do
    throw (IO.userError "wrong receiver, property, or consumption of a synthetic host reply")
  unless preservesInteractionOrder do
    throw (IO.userError "the evaluator did not preserve property, host-call, and throw order")

end

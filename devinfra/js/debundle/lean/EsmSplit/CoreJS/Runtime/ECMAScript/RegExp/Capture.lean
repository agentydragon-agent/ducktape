module

public import EsmSplit.CoreJS.Runtime.ECMAScript.RegExp.Substitution
import NativeJs.RegExp

public section

namespace CoreJS.RegExpCapture

abbrev Units := List UInt16

structure Branch where
  fixed : Units
  slot : Option Units

/-- Read literal ASCII up to the first metacharacter. Quoting a syntax
character consumes it, so escaped bars and parentheses never split groups. -/
private def literal : List Char → Option (Units × List Char)
  | [] => some ([], [])
  | '\\' :: c :: rest => do
    guard (NativeJs.RegExp.syntaxCharacter.contains c)
    let (units, tail) ← literal rest
    return (c.toNat.toUInt16 :: units, tail)
  | c :: rest => do
    if NativeJs.RegExp.syntaxCharacter.contains c then return ([], c :: rest)
    guard (32 ≤ c.toNat && c.toNat < 127)
    let (units, tail) ← literal rest
    return (c.toNat.toUInt16 :: units, tail)

/-- One nonempty alternative with at most one nonempty literal capture.
Leave assertions, quantifiers and nested groups unconsumed for rejection. -/
private def branch (cs : List Char) : Option (Branch × List Char) := do
  let (before, rest) ← literal cs
  if let '(' :: inside := rest then
    let (group, ')' :: after) ← literal inside | none
    guard (!group.isEmpty)
    let (suffix, tail) ← literal after
    return (⟨before ++ group ++ suffix, some group⟩, tail)
  guard (!before.isEmpty)
  return (⟨before, none⟩, rest)

private def branches (cs : List Char) : Nat → Option (List Branch)
  | 0 => none
  | n + 1 => do
    let (b, rest) ← branch cs
    match rest with
    | [] => return [b]
    | '|' :: more => return b :: (← branches more n)
    | _ => none

/-- Count slots across the entire disjunction, including branches that
might never match. Reject an unsupported suffix before scanning any input. -/
def compile (pattern : String) : Option (List Branch) := do
  guard (pattern.length ≤ 256)
  let choices ← branches pattern.toList 16
  guard (choices.countP (·.slot.isSome) == 1)
  return choices

structure Hit where
  matched : Units
  slot : Option Units
  rest : Units

@[expose] def attempt (b : Branch) (input : Units) : Option Hit :=
  if !b.fixed.isEmpty && b.fixed.isPrefixOf input then
    some ⟨b.fixed, b.slot, input.drop b.fixed.length⟩
  else none

/-- Each alternative gets a fresh slot. Commit to the first success at
this position before considering any later starting position. -/
@[expose] def first (choices : List Branch) (input : Units) : Option Hit :=
  choices.findSome? (fun b => attempt b input)

@[expose] def scan (choices : List Branch) (parts : List RegExpSubstitution.Part) :
    Nat → Units → Option Units
  | _, [] => some []
  | 0, _ :: _ => none
  | n + 1, c :: tail => do
    match first choices (c :: tail) with
    | none => return c :: (← scan choices parts n tail)
    | some hit =>
      let piece := RegExpSubstitution.expand parts hit.matched hit.slot
      return piece ++ (← scan choices parts n hit.rest)

/-- One step per original input unit suffices, since every match is
nonempty. Bound the input and template before allocating the result. -/
@[expose] def replace (choices : List Branch) (text replacement : JSString) : Option JSString := do
  let input := text.units
  guard (input.length ≤ 1024 && replacement.units.length ≤ 256)
  let parts ← RegExpSubstitution.parse true replacement.units
  return JSString.ofUnits (← scan choices parts input.length input)

end CoreJS.RegExpCapture

end

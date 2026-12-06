module

public import EsmSplit.CoreJS.Syntax

public section

namespace CoreJS

private def classEndpoint (unit : UInt16) : Bool :=
  let n := unit.toNat
  ('0'.toNat ≤ n && n ≤ '9'.toNat) || ('A'.toNat ≤ n && n ≤ 'Z'.toNat) ||
    ('a'.toNat ≤ n && n ≤ 'z'.toNat) ||
    (0x80 ≤ n && n != 0x2028 && n != 0x2029 && (n < 0xd800 || 0xdfff < n))

private def classRanges : List UInt16 → Option (List (UInt16 × UInt16))
  | [] => some []
  | first :: hyphen :: last :: rest => do
    guard (classEndpoint first && hyphen == 0x2d && classEndpoint last && first ≤ last)
    return (first, last) :: (← classRanges rest)
  | _ => none

private def hexValue (c : Char) : Option Nat := do
  if '0' ≤ c && c ≤ '9' then return c.toNat - '0'.toNat
  let lower := c.toLower
  guard ('a' ≤ lower && lower ≤ 'f')
  return lower.toNat - 'a'.toNat + 10

/-- Tokens for a restricted character class. A bare hyphen separates range endpoints.
An escaped hyphen denotes a literal. Unicode escapes denote individual UTF-16 units. -/
private def classTokens : List Char → Option (List (Option Nat))
  | [] => some []
  | '\\' :: 'u' :: a :: b :: c :: d :: rest => do
    let unit := (((← hexValue a) * 16 + (← hexValue b)) * 16 + (← hexValue c)) * 16 + (← hexValue d)
    return some unit :: (← classTokens rest)
  | '\\' :: '-' :: rest => do return some '-'.toNat :: (← classTokens rest)
  | '-' :: rest => do return none :: (← classTokens rest)
  | c :: rest => do
    guard (c.isAlphanum || c == '_' || c == ':' || c == '.')
    return some c.toNat :: (← classTokens rest)

private def validClassRanges : List (Option Nat) → Bool
  | [] => true
  | some lo :: none :: some hi :: rest => lo ≤ hi && validClassRanges rest
  | some _ :: rest => validClassRanges rest
  | _ => false

/-- Recognize flagless anchored patterns with a single leading character class
followed by zero or more characters of a second class. Construction preserves the
source verbatim. Matching this fragment is a separate operation. -/
def isAnchoredClassSequence (source : String) : Bool := Id.run do
  let some body := source.dropPrefix? "^[" | return false
  let some body := body.toString.dropSuffix? "]*$" | return false
  let [first, rest] := body.toString.splitOn "][" | return false
  return [first, rest].all fun part => !part.isEmpty &&
    ((classTokens part.toList).map validClassRanges).getD false

structure AnchoredClassPattern where
  excluded : List (UInt16 × UInt16)
  required : List (UInt16 × UInt16)

def AnchoredClassPattern.parse (source : String) : Option AnchoredClassPattern := do
  let body ← source.dropPrefix? "^[^"
  let [excluded, required] := body.toString.splitOn "]*[" | none
  guard (required.endsWith "]")
  let excluded ← classRanges (JSString.encode excluded)
  let required ← classRanges (JSString.encode (required.dropEnd 1).toString)
  guard (!excluded.isEmpty && !required.isEmpty)
  return { excluded, required }

/-- Match `^[^ranges]*[ranges]` without flags. The final class can match any
position before or at the first code unit that stops the negated class. -/
def AnchoredClassPattern.test (pattern : AnchoredClassPattern) (input : JSString) : Bool :=
  let contains := fun ranges unit => ranges.any fun (lo, hi) => lo ≤ unit && unit ≤ hi
  let rec scan : List UInt16 → Bool
    | [] => false
    | unit :: rest => contains pattern.required unit || (!contains pattern.excluded unit && scan rest)
  scan input.units

/-- Replace ASCII words matched by a literal between word boundaries, or a parenthesized
list of such literals. Captures are unobservable with a literal replacement without '$'. -/
def RegExpData.replaceWords (rx : RegExpData) (text replacement : JSString) : Option JSString := do
  let input ← text.toString?
  let literal ← replacement.toString?
  guard (!literal.contains '$' && input.toList.all (·.toNat < 128))
  guard (["", "i", "g", "gi"].contains rx.flags)
  let body ← rx.pattern.dropPrefix? "\\b"
  let body ← body.toString.dropSuffix? "\\b"
  let body := body.toString
  let alternatives := if body.startsWith "(" && body.endsWith ")" then
      ((body.drop 1).dropEnd 1).toString.splitOn "|"
    else [body]
  let word := fun (c : Char) => c.isAlphanum || c == '_'
  guard (alternatives.all fun s => !s.isEmpty && s.toList.all (fun c => c.toNat < 128 && word c))
  let foldCase := fun (s : String) => if rx.flags.contains 'i' then s.toLower else s
  let needles := alternatives.map foldCase
  let flush := fun (part : List Char) (used : Bool) =>
    let token := String.ofList part.reverse
    if (!used || rx.flags.contains 'g') && needles.contains (foldCase token) then (literal, true)
    else (token, used)
  let rec scan (part : List Char) (out : String) (used : Bool) : List Char → String
    | [] => out ++ (flush part used).1
    | c :: rest =>
      if word c then scan (c :: part) out used rest
      else
        let (piece, matched) := flush part used
        scan [] ((out ++ piece).push c) matched rest
  return scan [] "" false input.toList

end CoreJS

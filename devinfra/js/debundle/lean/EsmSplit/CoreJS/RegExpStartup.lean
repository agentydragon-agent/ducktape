module

public import EsmSplit.CoreJS.Value

@[expose] public section

/-! RegExp.test and String.match startup paths with bounded pattern support.
The protocol observes the hook, exec method and relevant flags through CoreJS
and declines patterns outside the available executors. -/

namespace CoreJS.RegExpStartup

structure RegexRead where
  receiver : WVal
  input : JSString
  source : String := ""
  flags : String := ""
  matchArray : Bool := false

inductive Pending where
  | regexExec (read : RegexRead)
  | stringMatchHook (pattern : WVal) (input : JSString)
  | stringMatchArray (input : JSString) (index : Nat)
  | stringMatchFields (array : WVal) (fields : List (String × WVal))
  | regexIndex (read : RegexRead)
  | regexSource (read : RegexRead)
  | regexFlag (read : RegexRead) (flag : Char) (rest : List Char)
  | forward

abbrev Next := Request × Option Pending

def propertyName (key : String) : WVal := .prim (.str key)

def word (c : Char) : Bool := c.isAlphanum || c == '_'

/-- Literal-only alternatives on ASCII input. Each alternative can be anchored
at the start or enclosed in word boundaries. A single capture around a word
does not affect the boolean result. Other regexp syntax needs full RegExpExec. -/
def literalAlternative (input : List Char) (pattern : String) (ignoreCase : Bool) : Option Bool := do
  let start := pattern.startsWith "^"
  let boundary := pattern.startsWith "\\b" && pattern.endsWith "\\b"
  let body := if start then (pattern.drop 1).toString
    else if boundary then ((pattern.drop 2).dropEnd 2).toString else pattern
  let text := if body.startsWith "(" && body.endsWith ")" then ((body.drop 1).dropEnd 1).toString else body
  let needle := (if ignoreCase then text.toLower else text).toList
  guard (!needle.isEmpty && needle.all word)
  let matchesAt := fun i =>
    needle.isPrefixOf (input.drop i) &&
      (!boundary || ((i == 0 || !(input[i-1]?).any word) && !(input[i+needle.length]?).any word))
  return if start then matchesAt 0 else (List.range (input.length + 1)).any matchesAt

/-- Test flagless anchored range classes or ASCII literal alternatives with
optional case insensitivity. -/
def regexpSearch (source flags : String) (text : JSString) : Option Bool := do
  if flags.isEmpty then
    if let some pattern := AnchoredClassPattern.parse source then
      return pattern.test text
    if let some bounds := boundedDecimalRange source then
      return boundedDecimalTest bounds text
  let input ← text.toString?
  guard (flags == "" || flags == "i")
  guard ((source.toList ++ input.toList).all (fun c => c.toNat < 128))
  let insensitive := flags == "i"
  let input := (if insensitive then input.toLower else input).toList
  let found ← (source.splitOn "|").mapM fun part => literalAlternative input part insensitive
  return found.any id

/-- The string-only match forms used during startup. The inner result holds
the UTF-16 index and the full match followed by any capture. -/
def startupMatch (source : String) (input : JSString) : Option (Option (Nat × List JSString)) := do
  if source == "\\s|\\/" then
    let characterMatches := fun u : UInt16 => u.toNat == 47 || Num.isSpace (Char.ofNat u.toNat)
    return (input.units.zipIdx.find? (fun (u, _) => characterMatches u)).map fun (unit, index) =>
      (index, [JSString.ofUnits [unit]])
  let name ← source.dropSuffix? "=([^;]+)"
  let name := name.toString
  guard (!name.isEmpty && name.toList.all (fun c => c.isAlphanum || c == '_'))
  let literalPrefix := (JSString.text (name ++ "=")).units
  return (List.range input.units.length).findSome? fun index => do
    let rest := input.units.drop index
    guard (literalPrefix.isPrefixOf rest)
    let captured := (rest.drop literalPrefix.length).takeWhile (· != 59)
    guard (!captured.isEmpty)
    return (index, [JSString.ofUnits (literalPrefix ++ captured), JSString.ofUnits captured])

def regexFlags (read : RegexRead) : List Char → Next
  | flag :: rest =>
    (.prim (.regExpGet (.flag flag)) [read.receiver], some (.regexFlag read flag rest))
  | [] =>
    if read.matchArray then
      match (if read.flags.isEmpty then startupMatch read.source read.input else none) with
      | some none => (.done (.prim .null), none)
      | some (some (index, values)) =>
        (.prim (.sparseArray []) (values.map fun value => .prim (.str value)),
          some (.stringMatchArray read.input index))
      | none => (.unknown "unsupported RegExp match pattern or flags", none)
    else match regexpSearch read.source read.flags read.input with
    | some result => (.done (.prim (.bool result)), none)
    | none => (.unknown "unsupported regular expression or input to RegExp.test", none)

def start (name : String) (receiver : WVal) (args : List WVal) : Option Next :=
  match name, receiver, args with
  | IntrinsicName.stringPrototypeMatch, .prim (.str input), pattern@(.handle _) :: _ =>
    some (.get pattern (.wellKnownSymbol .matchSymbol), some (.stringMatchHook pattern input))
  | IntrinsicName.regExpPrototypeMatch, pattern@(.handle _), .prim (.str input) :: _ =>
    let read : RegexRead := {receiver := pattern, input, matchArray := true}
    some (.get pattern (propertyName "exec"), some (.regexExec read))
  | IntrinsicName.regExpPrototypeTest, self@(.handle _), [.prim (.str text)] =>
    some (.get self (propertyName "exec"), some (.regexExec {receiver := self, input := text}))
  | _, _, _ => none

def resume (pending : Pending) (v : WVal) : Next :=
  match pending with
  | .stringMatchHook pattern input =>
    match v with
    | .prim .undef | .prim .null => (.unknown "String.match requires a modeled @@match hook", none)
    | _ => (.call v pattern [.prim (.str input)], some (.forward))
  | .stringMatchArray input index =>
    let fields := [("input", WVal.prim (.str input)), ("groups", WVal.prim .undef)]
    (.set v (propertyName "index") (.prim (.num (Float.ofNat index))),
      some (.stringMatchFields v fields))
  | .stringMatchFields array ((name, value) :: fields) =>
    (.set array (propertyName name) value, some (.stringMatchFields array fields))
  | .stringMatchFields array [] => (.done array, none)
  | .regexExec r =>
    if v matches .host IntrinsicName.regExpPrototypeExec then
      if r.matchArray then
        (.prim (.regExpGet .source) [r.receiver], some (.regexSource r))
      else (.get r.receiver (propertyName "lastIndex"), some (.regexIndex r))
    else (.unknown "RegExp.test with a replaced exec", none)
  | .regexIndex r =>
    if (match v with | .prim (.num n) => n == 0 | _ => false) then
      (.prim (.regExpGet .source) [r.receiver], some (.regexSource r))
    else (.unknown "RegExp.test with a nonzero or nonnumeric lastIndex", none)
  | .regexSource r =>
    match v with
    | .prim (.str source) =>
      match source.toString? with
      | some source => regexFlags {r with source} "dgimsuvy".toList
      | none => (.unknown "unpaired surrogate in RegExp source", none)
    | _ => (.unknown "missing RegExp source", none)
  | .regexFlag r flag flags =>
    match v with
    | .prim (.bool enabled) =>
      regexFlags {r with flags := if enabled then r.flags.push flag else r.flags} flags
    | _ => (.unknown "invalid RegExp flag slot", none)
  | .forward => (.done v, none)

end CoreJS.RegExpStartup

end

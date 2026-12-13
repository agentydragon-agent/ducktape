module

public import EsmSplit.CoreJS.JSString

@[expose] public section

namespace CoreJS.RegExpSubstitution

inductive Part where
  | literal (unit : UInt16)
  | matched

/-- Compile the supported part of ECMAScript GetSubstitution before looking
for matches. Only $$ and $& can consume a dollar. Prefix, suffix, capture and
other dollar forms decline the entire operation, even on a miss. -/
def parse : List UInt16 → Option (List Part)
  | [] => some []
  | c :: rest =>
    if c == 36 then
      match rest with
      | [] => none
      | t :: tail =>
        if t == 36 then (parse tail).map (.literal 36 :: ·)
        else if t == 38 then (parse tail).map (.matched :: ·)
        else none
    else (parse rest).map (.literal c :: ·)

/-- The matcher supplies a single UTF-16 code unit. Neither the inserted
literal text nor the matched unit is scanned again. -/
def expand (parts : List Part) (matched : UInt16) : List UInt16 :=
  parts.map fun
    | .literal c => c
    | .matched => matched

def replace (units : List UInt16) (text replacement : JSString) : Option JSString := do
  let parts ← parse replacement.units
  return JSString.ofUnits (text.units.flatMap fun c => if units.contains c then expand parts c else [c])

end CoreJS.RegExpSubstitution

end

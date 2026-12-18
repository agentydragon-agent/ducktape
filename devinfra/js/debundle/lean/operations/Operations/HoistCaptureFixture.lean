module

public import Operations.AlignedScalarFixture

public section

namespace EsmSplit.Approaches.Operations.HoistCaptureFixture

open CoreJS CoreJS.LinkedBehavior

/-- Hoists see a/read, an intervening non-function in b, then b/read.
The two read functions capture different cells with the same local name.
Both declarations of a/x resolve to its first cell. -/
def program (redirect : Bool) : Except String Program :=
  AlignedScalarFixture.decode [
    ("main.mjs", [7], "import {read as a} from './a.mjs'; import {read as b} from './b.mjs';" ++
      "export const result = 10 * a() + " ++ (if redirect then "a()" else "b()") ++ ";"),
    ("a.mjs", [0,2,3], "var x = 2; var x = 3; export function read() { return x; }"),
    ("b.mjs", [1,4,5], "var x = 7; const pad = 0; export function read() { return x; }")]

/-- Exercise a linker that returns the production CheckedLink witness. Report
the actual exported value after the closure calls, not just the link status. -/
def check (linker : (p : Program) → Except String (CheckedLink p World.probe [])) : IO Unit := do
  for redirect in [false,true] do
    let p ← IO.ofExcept (program redirect)
    let l ← IO.ofExcept (linker p)
    let .ok () s := Machine.runUnits 128 (unitsOf l.linked) l.ready |
      throw (IO.userError "captured function call failed")
    let exports ← IO.ofExcept (EntryExports.resolve p.entry l.linked)
    let some cell := exports.lookup "result" | throw (IO.userError "missing result")
    let .ok v _ := readCell cell s | throw (IO.userError "uninitialized result")
    unless v == (if redirect then .num 33 else .num 37) do
      throw (IO.userError "wrong captured binding after owner change")
  let p ← IO.ofExcept (program false)
  let bad := { p with modules := p.modules.map fun m =>
    if m.name == "b.mjs" then { m with body := (3,.expr .undef) :: m.body } else m }
  let .error reason := linker bad | throw (IO.userError "accepted duplicate occurrence")
  unless reason == "model: two statements have one identity" do
    throw (IO.userError ("unexpected duplicate refusal: " ++ reason))

end EsmSplit.Approaches.Operations.HoistCaptureFixture

end

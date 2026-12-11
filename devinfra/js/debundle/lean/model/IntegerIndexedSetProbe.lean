module

import EsmSplit.CoreJS.Eval

public section

open CoreJS

private def probe (key : String) : M World.probe Bool := do
  let parent ← alloc { proto := none, props := [], integerView := some ⟨"bytes", 1, .uint8⟩ }
  let child ← alloc { proto := some parent, props := [] }
  setProp (callFn 100) (.obj child) (.str key) (.num 9)
  return (← readOwnProperty child (.str key)).isSome

def main : IO Unit := do
  for key in ["0", "1", "-0", "01"] do
    match probe key { initialState World.probe 1 [] with region := 1 } with
    | .ok own _ => IO.println s!"key {key}: own property after write = {own}"
    | _ => throw (IO.userError s!"{key}: model did not complete")

end

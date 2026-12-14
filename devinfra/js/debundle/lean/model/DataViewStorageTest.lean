module

import EsmSplit.CoreJS.Runtime.ECMAScript.DataView

open CoreJS CoreJS.TypedArrays

public def main : IO Unit := do
  for buffer in [Buffer.zeroed 4 {}, .copied #[3, 4, 5, 6]] do
    let view : DataView.Window := ⟨0, 1, 2⟩
    let alias : DataView.Window := ⟨0, 2, 1⟩
    let memory : Memory := { littleEndian := true, buffers := #[buffer], views := #[⟨0, .uint8, 0, 4⟩] }
    let some (.ret .undef, changed) := write s!"{viewPrefix}0" "2" (.num 99) memory
      | throw (IO.userError "typed write failed")
    unless view.read changed 1 == some 99 && alias.read changed 0 == some 99 do
      throw (IO.userError "views lost the typed write")
    let some next := alias.write changed 0 0 | throw (IO.userError "DataView write failed")
    let some actual := next.buffers[0]? | throw (IO.userError "lost buffer")
    unless view.read next 1 == some 0 && view.read next 0 == buffer.read 1 &&
        decode true .uint8 actual 2 == some 0 do
      throw (IO.userError "shared storage did not reflect the zero write")
    unless (view.read next 2).isNone && (view.write next 2 9).isNone do
      throw (IO.userError "read or wrote the neighbor byte")
    for buffers in [#[], #[Buffer.copied #[1, 2]]] do
      let stale := { next with buffers }
      unless (view.read stale 0).isNone && (view.write stale 0 9).isNone do
        throw (IO.userError "accepted missing or truncated backing storage")

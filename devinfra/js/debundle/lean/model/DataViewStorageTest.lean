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
  let buffer := Buffer.copied #[1, 2, 3, 4]
  let memory : Memory := { littleEndian := false, buffers := #[buffer] }
  let .ok view := DataView.window 0 buffer [.prim (.num 1.9), .prim (.num 2.9)]
    | throw (IO.userError "fractional indices failed")
  let .ok updated := view.setUint8 memory (.prim (.num 1)) (.prim (.num 258))
    | throw (IO.userError "byte write failed")
  let .ok 2 := view.getUint8 updated (.prim (.num 1))
    | throw (IO.userError "wrong value after byte conversion")
  let .error (.error .range _) := view.getUint8 memory (.prim (.num 2))
    | throw (IO.userError "view boundary did not throw")
  let .error (.error .range _) := DataView.window 0 buffer [.prim (.num 5), .handle 0]
    | throw (IO.userError "converted length before checking offset")
  let .error (.unknown _) := DataView.window 0 buffer [.handle 0]
    | throw (IO.userError "skipped an effectful conversion")
  let .error (.error .range _) := DataView.window 0 buffer [.prim (.num 1), .prim (.num 4)]
    | throw (IO.userError "accepted an overlong window")
  let .ok empty := DataView.window 0 buffer [.prim (.num 4), .prim .undef]
    | throw (IO.userError "empty tail was refused")
  unless empty.byteLength == 0 && (DataView.lookup #[view] (DataView.identity 0)).isSome &&
      (DataView.lookup #[view] "data view 00").isNone &&
      (DataView.lookup #[view] s!"{viewPrefix}0").isNone do
    throw (IO.userError "invalid DataView metadata or brand")
  let views := #[view]
  for receiver in [DataView.prototype, s!"{viewPrefix}0", DataView.identity 1] do
    let some (.throw (.error .type _), _, _) :=
      DataView.talk (.host DataView.getter (.host receiver) [] false) views memory
      | throw (IO.userError "a non-view borrowed DataView.prototype.getUint8")
  let some (.unknown _, _, _) :=
    DataView.talk (.host DataView.ctor (.host DataView.ctor) [.host (bufferName 1)] true) views memory
    | throw (IO.userError "an unallocated backing store supplied a view")
  let some (.unknown _, _, _) :=
    DataView.talk (.host DataView.getter (.host (DataView.identity 0)) [] false) views
      {memory with buffers := #[]}
    | throw (IO.userError "an absent backing store supplied a byte")

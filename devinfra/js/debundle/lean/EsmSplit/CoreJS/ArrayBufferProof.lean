module

import Std.Data.HashMap.Lemmas
public import EsmSplit.CoreJS.Runtime.ECMAScript.ArrayBuffer

public section

namespace CoreJS.ArrayBuffer

open TypedArrays

theorem allocate_frame (m : Memory) (size : Nat) (fits : size ≤ m.maxBufferBytes) :
    allocate m size = (.done (.host (bufferName m.buffers.size)),
      {m with buffers := m.buffers.push (.zeroed size {})}) := by
  simp [allocate, Nat.not_lt.mpr fits]

theorem allocate_budget (m : Memory) (size : Nat) (large : m.maxBufferBytes < size) :
    ∃ reason, allocate m size = (.unknown reason, m) := by
  simp [allocate, large]

theorem allocate_storage (m : Memory) (size : Nat) (fits : size ≤ m.maxBufferBytes) :
    let next := (allocate m size).2
    next.buffers[m.buffers.size]? = some (.zeroed size {}) ∧
    (∀ i < m.buffers.size, next.buffers[i]? = m.buffers[i]?) ∧
    (∀ i < size, (next.buffers[m.buffers.size]?.bind (·.read i)) = some 0) := by
  rw [allocate_frame m size fits]
  refine ⟨by simp, ?_, ?_⟩
  · intro i hi
    simp [Array.getElem?_push, hi, Nat.ne_of_lt hi]
  · intro i hi
    simp [Buffer.read, hi]

/-- The typed-array constructor must reuse the fresh slot, including
for an empty buffer. No byte copy or second allocation occurs. -/
theorem allocate_view (m : Memory) (size : Nat) (fits : size ≤ m.maxBufferBytes)
    (name : String) (decoded : bufferIndex? name = some m.buffers.size) (target : WVal) :
    let next := (allocate m size).2
    TypedArrays.construct next .uint8 target [.host name] =
      view next .uint8 target m.buffers.size 0 size := by
  rw [allocate_frame m size fits]
  simp [TypedArrays.construct, bufferView, backing?, decoded, Buffer.size, IntegerViewKind.width, Nat.mod_one]

theorem storage_incomplete (m : Memory) (name : String) (id : Nat) (v : View)
    (found : identityIndex viewPrefix name = some id) (slot : m.views[id]? = some v)
    (short : ∀ b, m.buffers[v.buffer]? = some b → b.size < v.byteOffset + v.length * v.kind.width) :
    storage m name = none := by
  cases bytes : m.buffers[v.buffer]? with
  | none => simp [storage, found, slot, bytes]
  | some b =>
    have out := Nat.not_le.mpr (short b bytes)
    simp [storage, found, slot, bytes, out, guard]

theorem storage_denied (m : Memory) (name : String) (absent : storage m name = none)
    (key : String) (value : Primitive) (notBuffer : bufferIndex? name = none) :
    read m name key = none ∧ write name key value m = none := by
  simp [TypedArrays.read, write, backing?, notBuffer, absent]

end CoreJS.ArrayBuffer

end

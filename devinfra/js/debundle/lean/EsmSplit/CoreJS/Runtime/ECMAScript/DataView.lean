module

import Std.Data.HashMap.Lemmas

public import EsmSplit.CoreJS.Runtime.ECMAScript.TypedArrays.Operations

@[expose] public section

namespace CoreJS.DataView

open TypedArrays

/-- A fixed byte window. Its identity belongs to the realm, not to the
underlying buffer, and it never snapshots the contents. -/
structure Window where
  buffer : Nat
  byteOffset : Nat
  byteLength : Nat

/-- Validate the *whole* window against the current store. A missing store
or stale descriptor is not evidence of an ECMAScript range error. -/
def Window.storage (view : Window) (memory : Memory) : Option Buffer := do
  let bytes ← memory.buffers[view.buffer]?
  guard (view.byteOffset + view.byteLength ≤ bytes.size)
  return bytes

def Window.read (view : Window) (memory : Memory) (index : Nat) : Option UInt8 := do
  let bytes ← view.storage memory
  guard (index < view.byteLength)
  bytes.read (view.byteOffset + index)

def Window.write (view : Window) (memory : Memory) (index : Nat) (value : UInt8) : Option Memory := do
  let bytes ← view.storage memory
  guard (index < view.byteLength)
  let updated := bytes.write (view.byteOffset + index) value
  return { memory with buffers := memory.buffers.set! view.buffer updated }

theorem storage_iff {view : Window} {memory : Memory} {bytes : Buffer} :
    view.storage memory = some bytes ↔
      memory.buffers[view.buffer]? = some bytes ∧ view.byteOffset + view.byteLength ≤ bytes.size := by
  cases h : memory.buffers[view.buffer]? with
  | none => simp [Window.storage, h]
  | some b =>
    by_cases fits : view.byteOffset + view.byteLength ≤ b.size
    · simp [Window.storage, h, fits, guard, failure]
      exact fun eq => eq ▸ fits
    · simp [Window.storage, h, fits, guard, failure]
      rintro rfl
      omega

theorem write_bytes (bytes : Buffer) (i j : Nat) (value : UInt8) (inside : i < bytes.size) :
    (bytes.write i value).read j = if i = j then some value else bytes.read j := by
  cases bytes with
  | zeroed size writes =>
    change i < size at inside
    by_cases same : i = j
    · subst j
      by_cases zero : value = 0 <;> simp [Buffer.write, Buffer.read, inside, zero, Std.HashMap.getD_erase]
    · by_cases zero : value = 0 <;>
        simp [Buffer.write, Buffer.read, same, zero, Std.HashMap.getD_insert, Std.HashMap.getD_erase]
  | copied bytes =>
    change i < bytes.size at inside
    simp [Buffer.write, Buffer.read, Array.set!, Array.getElem?_setIfInBounds, inside]

/-- A successful write changes exactly one byte of the selected buffer.
All other buffers, integer views, allocation limits and pending copies stay put. -/
theorem write_frame {view : Window} {memory next : Memory} {index : Nat} {value : UInt8}
    (wrote : view.write memory index value = some next) :
    index < view.byteLength ∧
    ∃ before after : Buffer,
      view.storage memory = some before ∧ view.storage next = some after ∧
      next = { memory with buffers := memory.buffers.set! view.buffer after } ∧
      after.size = before.size ∧
      ∀ j, after.read j = if view.byteOffset + index = j then some value else before.read j := by
  cases h : view.storage memory with
  | none => simp [Window.write, h] at wrote
  | some bytes =>
    by_cases inside : index < view.byteLength
    · simp [Window.write, h, inside, guard] at wrote
      subst next
      obtain ⟨found, fits⟩ := storage_iff.mp h
      have existsSlot := (Array.getElem?_eq_some_iff.mp found).choose
      have size : (bytes.write (view.byteOffset + index) value).size = bytes.size := by
        cases bytes <;> simp [Buffer.write, Buffer.size, Array.set!]
      refine ⟨inside, bytes, bytes.write (view.byteOffset + index) value, rfl, storage_iff.mpr ⟨?_, ?_⟩,
        rfl, size, fun j => write_bytes _ _ _ _ (by omega)⟩
      · simp [Array.set!, Array.getElem?_setIfInBounds, existsSlot]
      · rwa [size]
    · simp [Window.write, h, inside, guard, failure] at wrote

end CoreJS.DataView

end

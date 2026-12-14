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
      by_cases zero : value = 0 <;> simp [Buffer.write, Buffer.read, inside, zero]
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
      · simp [existsSlot]
      · rwa [size]
    · simp [Window.write, h, inside, guard, failure] at wrote

/-- The DataView brand is an allocated slot in a separate namespace. It
cannot be acquired by setting a prototype or reusing a typed-array ID. -/
def identity (index : Nat) := s!"data view {index}"

def lookup (views : Array Window) (receiver : String) : Option Window := do
  let id ← identityIndex "data view " receiver
  guard (receiver == identity id)
  views[id]?

/-- Offset precedes length, including the check against the current byte length.
Nonprimitive conversions can run code, so decline before bypassing an effect. -/
def indexOf : WVal → Except Abort Nat
  | .prim p => toIndex p
  | _ => .error (.unknown "DataView index conversion requires a primitive")

def window (buffer : Nat) (bytes : Buffer) (args : List WVal) : Except Abort Window := do
  let offset ← indexOf (args[0]?.getD (.prim .undef))
  if offset > bytes.size then throw (.error .range "DataView offset exceeds the buffer")
  let length ← match args[1]? with
    | none | some (WVal.prim .undef) => pure (bytes.size - offset)
    | some value => indexOf value
  if offset + length > bytes.size then throw (.error .range "DataView length exceeds the buffer")
  return ⟨buffer, offset, length⟩

/-- Explicit conversion before checking the index is observable even for
an out-of-bounds store (e.g. a BigInt value). -/
def Window.setUint8 (view : Window) (memory : Memory) (offset value : WVal) : Except Abort Memory := do
  let index ← indexOf offset
  let .prim p := value | throw (.unknown "DataView byte conversion requires a primitive")
  let n ← toNumber p.val
  if (view.storage memory).isNone then throw (.unknown "unavailable DataView storage")
  let some next := view.write memory index (Num.toUint32 n).toUInt8
    | throw (.error .range "DataView index exceeds the view")
  return next

def Window.getUint8 (view : Window) (memory : Memory) (offset : WVal) : Except Abort UInt8 := do
  let index ← indexOf offset
  if (view.storage memory).isNone then throw (.unknown "unavailable DataView storage")
  if index ≥ view.byteLength then throw (.error .range "DataView index exceeds the view")
  let some byte := view.read memory index | throw (.unknown "unavailable DataView byte")
  return byte

def ctor := IntrinsicName.ofPath "DataView"
def prototype := IntrinsicName.ofPath "DataView.prototype"
def getter := IntrinsicName.ofPath "DataView.prototype.getUint8"
def setter := IntrinsicName.ofPath "DataView.prototype.setUint8"

def isObject (name : String) : Bool :=
  name == prototype || (identityIndex "data view " name).any fun id => name == identity id

def ref (views : Array Window) (memory : Memory) : HostRef → Option HostValue
  | .property owner key => do
    if owner == ctor && key == "prototype" then return .identity prototype
    if owner != prototype then
      let view ← lookup views owner
      let _ ← view.storage memory
      match key with
      | "buffer" => return .identity (bufferName view.buffer)
      | "byteLength" => return number view.byteLength
      | "byteOffset" => return number view.byteOffset
      | _ => pure ()
    match key with
    | "constructor" => return .identity ctor
    | "getUint8" => return .identity getter
    | "setUint8" => return .identity setter
    | _ => none
  | _ => none

def failureReply : Abort → Request
  | .error kind msg => .throw (.error kind msg)
  | .unknown why => .unknown why

/-- Arguments have already been evaluated. Only the intrinsic new target
uses this fixed prototype; proxies and other opaque sources stay unsupported. -/
def talk (msg : Told) (views : Array Window) (memory : Memory) :
    Option (Request × Array Window × Memory) := do
  let .host fn target args constructCall := msg | none
  if fn == ctor then
    unless constructCall do return (.throw (.error .type "DataView requires new"), views, memory)
    let .host name := target | return (.unknown "unsupported DataView new target", views, memory)
    guard (name == ctor)
    let .host source := args.headD (.prim .undef)
      | return (.throw (.error .type "DataView requires an ArrayBuffer"), views, memory)
    let some (buffer, bytes) := backing? memory source
      | return (.unknown "unavailable DataView backing buffer", views, memory)
    match window buffer bytes args.tail with
    | .error why => return (failureReply why, views, memory)
    | .ok view => return (.done (.host (identity views.size)), views.push view, memory)
  guard (!constructCall)
  if fn == IntrinsicName.objectGetPrototypeOf then
    let [.host name] := args | none
    let _ ← lookup views name
    return (.done (.host prototype), views, memory)
  guard (fn == getter || fn == setter)
  let some view := (match target with | .host name => lookup views name | _ => none)
    | return (.throw (.error .type "incompatible DataView receiver"), views, memory)
  let offset := args.headD (.prim .undef)
  if fn == getter then
    match view.getUint8 memory offset with
    | .error why => return (failureReply why, views, memory)
    | .ok byte => return (.done (.prim (.num (Float.ofNat byte.toNat))), views, memory)
  match view.setUint8 memory offset (args.getD 1 (.prim .undef)) with
  | .error why => return (failureReply why, views, memory)
  | .ok next => return (.done (.prim .undef), views, next)

/-- A successful construction over a checked backing slot only appends
the new descriptor. The memory and every existing view are retained. -/
theorem construct_frame {memory : Memory} {source : String} {buffer : Nat} {bytes : Buffer}
    {args : List WVal} {view : Window} (views : Array Window)
    (found : backing? memory source = some (buffer, bytes))
    (ready : window buffer bytes args = .ok view) :
    talk (.host ctor (.host ctor) (.host source :: args) true) views memory =
      some (.done (.host (identity views.size)), views.push view, memory) := by
  simp [talk, found, ready, guard]

/-- A read through any valid alias is a snapshot of the current store,
with no state change at the host boundary. -/
theorem get_frame {memory : Memory} {views : Array Window} {name : String}
    {view : Window} {offset : WVal} {byte : UInt8}
    (brand : lookup views name = some view)
    (read : view.getUint8 memory offset = .ok byte) :
    talk (.host getter (.host name) [offset] false) views memory =
      some (.done (.prim (.num (Float.ofNat byte.toNat))), views, memory) := by
  have notCtor : (getter == ctor) = false := by decide
  have notProto : (getter == IntrinsicName.objectGetPrototypeOf) = false := by decide
  simp [talk, notCtor, notProto, brand, read, guard]

theorem set_frame {memory next : Memory} {views : Array Window} {name : String}
    {view : Window} {offset value : WVal}
    (brand : lookup views name = some view)
    (write : view.setUint8 memory offset value = .ok next) :
    talk (.host setter (.host name) [offset, value] false) views memory =
      some (.done (.prim .undef), views, next) := by
  have notCtor : (setter == ctor) = false := by decide
  have notProto : (setter == IntrinsicName.objectGetPrototypeOf) = false := by decide
  have notGet : (setter == getter) = false := by decide
  simp [talk, notCtor, notProto, notGet, brand, write, guard]

end CoreJS.DataView

end

module

public import EsmSplit.CoreJS.Runtime.ECMAScript.TypedArrays.Operations

@[expose] public section

namespace CoreJS.ArrayBuffer

open TypedArrays

def identity := IntrinsicName.ofPath "ArrayBuffer"
def prototype := IntrinsicName.ofPath "ArrayBuffer.prototype"

/-- AllocateArrayBuffer for the fixed intrinsic new target. The caller
checks ToIndex first. Resource limits are not JavaScript exceptions. -/
def allocate (memory : Memory) (size : Nat) : Request × Memory :=
  if size > memory.maxBufferBytes then
    (.unknown s!"ArrayBuffer allocation needs {size} bytes, exceeding the {memory.maxBufferBytes}-byte buffer budget", memory)
  else
    (.done (.host (bufferName memory.buffers.size)),
     { memory with buffers := memory.buffers.push (.zeroed size {}) })

/-- Argument evaluation precedes the call. ToIndex precedes GetArrayBufferMaxByteLength,
so a range error is observable even with an effectful options object.
Stop before ToPrimitive or any options getter that could run user code. -/
def construct (memory : Memory) (args : List WVal) : Request × Memory :=
  match args.headD (.prim .undef) with
  | .prim (.bigint _) => (.throw (.error .type "cannot convert a BigInt to a number"), memory)
  | .prim value =>
    match toIndex value with
    | .error (.error kind message) => (.throw (.error kind message), memory)
    | .error (.unknown reason) => (.unknown reason, memory)
    | .ok size =>
      match args.getD 1 (.prim .undef) with
      | .prim _ => allocate memory size
      | _ => (.unknown "ArrayBuffer options require maxByteLength lookup", memory)
  | _ => (.unknown "ArrayBuffer length requires primitive conversion", memory)

/-- Only an explicitly identified constructor in the current realm may
supply these answers. The prototype is fixed on that constructor. -/
def talk (msg : Told) (memory : Memory) : Option (Request × Memory) := do
  let .host fn target args newCall := msg | none
  if fn == identity then
    if !newCall then return (.throw (.error .type "ArrayBuffer requires new"), memory)
    let .host name := target | return (.unknown "unsupported ArrayBuffer new target", memory)
    unless name == identity do return (.unknown "unsupported ArrayBuffer new target", memory)
    return construct memory args
  guard (fn == IntrinsicName.objectGetPrototypeOf && !newCall)
  let [.host name] := args | none
  let _ ← backing? memory name
  return (.done (.host prototype), memory)

def ref (memory : Memory) : HostRef → Option HostValue
  | .property owner key => do
    if owner == identity && key == "prototype" then return .identity prototype
    guard (key == "constructor" && (owner == prototype || (backing? memory owner).isSome))
    return .identity identity
  | _ => none

def isObject (name : String) : Bool :=
  name == prototype || (bufferIndex? name).isSome

end CoreJS.ArrayBuffer

end

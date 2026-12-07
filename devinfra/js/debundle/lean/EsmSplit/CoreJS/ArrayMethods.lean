import EsmSplit.CoreJS.ArrayCallbacks
import EsmSplit.CoreJS.ArrayFlat
import EsmSplit.CoreJS.Value

/-! Ordinary array methods for host worlds with the standard Array species.
The conversation runs callbacks and property operations in the CoreJS evaluator. -/

namespace CoreJS.ArrayMethods

structure Concat where
  remaining : List WVal
  count : Nat := 0
  values : List WVal := []
  holes : List Nat := []

inductive ConcatStage where
  | brand (receiver : WVal)
  | constructor
  | spreadable (source : WVal)
  | length (source : WVal)
  | present (source : WVal) (length index : Nat)
  | item (source : WVal) (length index : Nat)

structure Push where
  array : WVal
  remaining : List WVal
  index : Nat := 0

inductive PushStage where
  | brand
  | length
  | written
  | descriptor
  | writable
  | updatedLength

inductive Pending where
  | flat (p : ArrayFlat.Pending)
  | callbacks (p : ArrayCallbacks.Pending)
  | concat (c : Concat) (stage : ConcatStage)
  | push (p : Push) (stage : PushStage)
  | result

abbrev Next := Request × Option Pending

private def callbacksNext (next : ArrayCallbacks.Next) : Next :=
  (next.1, next.2.map Pending.callbacks)

def start (fn : String) (array : WVal) (args : List WVal) : Option Next := do
  if let some (request, pending) := ArrayFlat.start fn array args then
    return (request, pending.map Pending.flat)
  if fn == "Array.prototype.concat" then
    return (.call (.host "intrinsic.Array.isArray") (.prim .undef) [array],
      some (.concat { remaining := array :: args } (.brand array)))
  if fn == "Array.prototype.push" then
    return (.call (.host "intrinsic.Array.isArray") (.prim .undef) [array],
      some (.push { array, remaining := args } .brand))
  return callbacksNext (← ArrayCallbacks.start fn array args)

private def concatNext (c : Concat) : Next :=
  match c.remaining with
  | [] => (.prim (.sparseArray c.holes) c.values.reverse, some .result)
  | source :: remaining =>
    (.prim .isConcatSpreadable [source], some (.concat {c with remaining} (.spreadable source)))

private def concatIndex (c : Concat) (source : WVal) (length index : Nat) : Next :=
  if index < length then
    (.has (.prim (.str (toString index))) source, some (.concat c (.present source length index)))
  else concatNext c

private def concatAdd (c : Concat) (value : WVal) : Concat :=
  {c with count := c.count + 1, values := value :: c.values}

/-- The result has the intrinsic array species and remains private through all
source reads. Missing indices advance its length without defining a property. -/
private def concatResume (c : Concat) (stage : ConcatStage) (value : WVal) : Next :=
  match stage, value with
  | .brand receiver, .prim (.bool true) =>
    (.get receiver (.prim (.str "constructor")), some (.concat c .constructor))
  | .brand _, _ => (.unknown "Array.concat requires an ordinary array receiver", none)
  | .constructor, .host "Array.prototype.constructor" | .constructor, .host "intrinsic.Array"
  | .constructor, .prim .undef => concatNext c
  | .constructor, _ => (.unknown "Array.concat requires the intrinsic array species", none)
  | .spreadable source, .prim (.bool true) =>
    (.get source (.prim (.str "length")), some (.concat c (.length source)))
  | .spreadable source, .prim (.bool false) =>
    if c.count < 4294967295 then concatNext (concatAdd c source)
    else (.unknown "Array.concat result length exceeds an ordinary array's limit", none)
  | .length source, .prim (.num n) =>
    let length := n.toUInt64.toNat
    if n >= 0 && n == Float.ofNat length && c.count + length <= 4294967295 then
      concatIndex c source length 0
    else (.unknown "unsupported length of spreadable Array.concat source", none)
  | .length _, _ => (.unknown "unsupported length of spreadable Array.concat source", none)
  | .present source length index, .prim (.bool true) =>
    (.get source (.prim (.str (toString index))), some (.concat c (.item source length index)))
  | .present source length index, .prim (.bool false) =>
    let next := {(concatAdd c (.prim .undef)) with holes := c.count :: c.holes}
    concatIndex next source length (index + 1)
  | .item source length index, item => concatIndex (concatAdd c item) source length (index + 1)
  | _, _ => (.unknown "unexpected Array.concat observation", none)

private def pushNext (p : Push) : Next :=
  match p.remaining with
  | value :: remaining =>
    if p.index < 4294967295 then
      (.set p.array (.prim (.str (toString p.index))) value,
        some (.push {p with remaining, index := p.index + 1} .written))
    else (.unknown "Array.push exceeds the largest array length", none)
  | [] =>
    (.prim .getOwnPropertyDescriptor [p.array, .prim (.str "length")], some (.push p .descriptor))

/-- Indexed Set grows the ordinary array in place. The final Set of `length`
is represented only when that writable data property already has the same value. -/
private def pushResume (p : Push) (stage : PushStage) (value : WVal) : Next :=
  match stage, value with
  | .brand, .prim (.bool true) => (.get p.array (.prim (.str "length")), some (.push p .length))
  | .brand, _ => (.unknown "Array.push requires an ordinary array receiver", none)
  | .length, .prim (.num n) =>
    let index := n.toUInt64.toNat
    if n >= 0 && n == Float.ofNat index && index <= 4294967295 then pushNext {p with index}
    else (.unknown "unsupported Array.push length", none)
  | .written, .prim .undef => pushNext p
  | .descriptor, desc@(.handle _) => (.get desc (.prim (.str "writable")), some (.push p .writable))
  | .writable, .prim (.bool true) =>
    (.get p.array (.prim (.str "length")), some (.push p .updatedLength))
  | .updatedLength, .prim (.num n) =>
    if n == Float.ofNat p.index then (.done value, none)
    else (.unknown "Array.push requires an additional array length change", none)
  | .writable, .prim (.bool false) => (.unknown "Array.push requires a writable array length", none)
  | _, _ => (.unknown "unexpected Array.push observation", none)

def resume (pending : Pending) (value : WVal) : Next :=
  match pending, value with
  | .callbacks p, v => callbacksNext (ArrayCallbacks.resume p v)
  | .flat p, v =>
    let (request, next) := ArrayFlat.resume p v
    (request, next.map Pending.flat)
  | .concat c stage, v => concatResume c stage v
  | .push p stage, v => pushResume p stage v
  | .result, v => (.done v, none)

end CoreJS.ArrayMethods

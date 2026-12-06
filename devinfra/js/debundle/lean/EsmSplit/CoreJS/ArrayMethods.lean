import EsmSplit.CoreJS.ArrayCallbacks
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

structure FlatCursor where
  array : WVal
  length : Nat
  depth : Nat
  index : Nat := 0

structure Flat where
  cursors : List FlatCursor := []
  values : List WVal := []
  count : Nat := 0

inductive FlatStage where
  | receiver (array : WVal) (depth : Nat)
  | length (array : WVal) (depth : Nat) (root : Bool)
  | constructor
  | present (cursor : FlatCursor)
  | item (depth : Nat)
  | brand (item : WVal) (depth : Nat)

inductive Pending where
  | flat (f : Flat) (stage : FlatStage)
  | callbacks (p : ArrayCallbacks.Pending)
  | concat (c : Concat) (stage : ConcatStage)
  | push (p : Push) (stage : PushStage)
  | result

abbrev Next := Request × Option Pending

private def callbacksNext (next : ArrayCallbacks.Next) : Next :=
  (next.1, next.2.map Pending.callbacks)

def start (fn : String) (array : WVal) (args : List WVal) : Option Next := do
  if fn == "Array.prototype.flat" then
    let depth ← match args.headD (.prim .undef) with
      | .prim .undef => some 1
      | .prim (.num n) => if n == Float.ofNat n.toUInt64.toNat then some n.toUInt64.toNat else none
      | _ => none
    return (.call (.host "intrinsic.Array.isArray") (.prim .undef) [array], some (.flat {} (.receiver array depth)))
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

/-- FlattenIntoArray captures each source length on entry and checks presence before
reading each element. The caller cannot observe the intrinsic species result until return. -/
private def flatNext (f : Flat) : List FlatCursor → Next
  | [] => (.prim (.sparseArray []) f.values.reverse, some .result)
  | cursor :: rest =>
    if cursor.index < cursor.length then
      let pending := {f with cursors := {cursor with index := cursor.index + 1} :: rest}
      (.has (.prim (.str (toString cursor.index))) cursor.array, some (.flat pending (.present cursor)))
    else flatNext f rest

private def flatAppend (f : Flat) (v : WVal) : Next :=
  if f.count < 4294967295 then
    flatNext {f with count := f.count + 1, values := v :: f.values} f.cursors
  else (.unknown "Array.flat exceeds the modeled array length", none)

private def flatResume (f : Flat) (stage : FlatStage) (value : WVal) : Next :=
  match stage, value with
  | .receiver array depth, .prim (.bool true) =>
    (.get array (.prim (.str "length")), some (.flat f (.length array depth true)))
  | .length array depth root, .prim (.num n) =>
    let length := n.toUInt64.toNat
    if n != Float.ofNat length || length > 4294967295 then (.unknown "unsupported Array.flat source length", none)
    else
      let f := {f with cursors := {array, length, depth} :: f.cursors}
      if root then (.get array (.prim (.str "constructor")), some (.flat f .constructor))
      else flatNext f f.cursors
  | .constructor, .host "Array.prototype.constructor" | .constructor, .host "intrinsic.Array"
  | .constructor, .prim .undef => flatNext f f.cursors
  | .present cursor, .prim (.bool true) =>
    (.get cursor.array (.prim (.str (toString cursor.index))), some (.flat f (.item cursor.depth)))
  | .present _, .prim (.bool false) => flatNext f f.cursors
  | .item 0, v => flatAppend f v
  | .item (depth + 1), v =>
    (.call (.host "intrinsic.Array.isArray") (.prim .undef) [v], some (.flat f (.brand v depth)))
  | .brand item depth, .prim (.bool true) =>
    (.get item (.prim (.str "length")), some (.flat f (.length item depth false)))
  | .brand item _, .prim (.bool false) => flatAppend f item
  | _, _ => (.unknown "unsupported Array.flat receiver or species", none)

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
  | .flat f stage, v => flatResume f stage v
  | .concat c stage, v => concatResume c stage v
  | .push p stage, v => pushResume p stage v
  | .result, v => (.done v, none)

end CoreJS.ArrayMethods

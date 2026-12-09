module

public import EsmSplit.CoreJS.ArrayCallbacks
public import EsmSplit.CoreJS.ArrayConcat
public import EsmSplit.CoreJS.ArrayFlat
public import EsmSplit.CoreJS.ArrayIncludes
public import EsmSplit.CoreJS.ArrayPush
public import EsmSplit.CoreJS.ArraySequence
public import EsmSplit.CoreJS.ArraySlice
public import EsmSplit.CoreJS.ObjectAssign
public import EsmSplit.CoreJS.OwnEnumeration
public import EsmSplit.CoreJS.PromiseStartup
public import EsmSplit.CoreJS.RegExpStartup
public import EsmSplit.CoreJS.SetMethods

@[expose] public section

/-! Reusable host conversations for native ECMAScript startup builtins.
Host names are identities, supplied by the world's selected observations.
The implementation leaves unmodeled calls, asynchronous jobs, and GC to
the embedding. -/

namespace CoreJS.ECMAScriptStartup

inductive Pending where
  | arrayCallbacks (value : ArrayCallbacks.Pending)
  | arrayConcat (value : ArrayConcat.Pending)
  | arrayFlat (value : ArrayFlat.Pending)
  | arrayIncludes (value : ArrayIncludes.Pending)
  | arrayPush (value : ArrayPush.Pending)
  | arraySequence (value : ArraySequence.Pending)
  | arraySlice (value : ArraySlice.Pending)
  | objectAssign (value : ObjectAssign.Pending)
  | ownEnumeration (value : OwnEnumeration.Pending)
  | regexp (value : RegExpStartup.Pending)
  | setIteration (value : SetMethods.Pending)
  | promise (value : PromiseStartup.Pending)
  | objectFromConstructor
  | finalizer (callback : WVal)
  | ownNames
  | hasOwn (key : String)
  | forward

structure State where
  promises : PromiseStartup.State := {}
  finalizerCallbacks : Array WVal := #[]

abbrev Next := Request × Option Pending × State

def isResolver := PromiseStartup.isResolver

def isFinalizer (name : String) : Bool := name.startsWith "finalization registry "

def finalizerName (index : Nat) : String := s!"finalization registry {index}"

def State.ref (s : State) (owner key : String) : Option HostValue := do
  guard (key == "finalizeAllImmediately" && (List.range s.finalizerCallbacks.size).any (fun n => owner == finalizerName n))
  return .undef

def liftNext {α : Type} (wrap : α → Pending) (s : State) (next : Request × Option α) : Next :=
  (next.1, next.2.map wrap, s)

def promiseNext (s : State) (next : PromiseStartup.Next) : Next :=
  let (request, pending, promises) := next
  (request, pending.map .promise, {s with promises})

def enumerate (kind : OwnEnumeration.Kind) (name : String) (args : List WVal) (s : State) : Next :=
  match OwnEnumeration.start kind args with
  | some next => liftNext .ownEnumeration s next
  | none => (.unknown s!"unimplemented host function {name}", none, s)

def start (name : String) (receiver : WVal) (args : List WVal) (construct : Bool) (s : State) : Option Next := do
  if let some next := PromiseStartup.start name receiver args construct s.promises then
    return promiseNext s next
  if construct then
    if name == IntrinsicName.object then
      -- Object(value) with a different new target uses
      -- OrdinaryCreateFromConstructor and does not coerce value.
      let .handle _ := receiver | none
      return (.get receiver (.prim (.str "prototype")), some .objectFromConstructor, s)
    let IntrinsicName.finalizationRegistry := name | none
    let .host IntrinsicName.finalizationRegistry := receiver | none
    let callback := args.headD (.prim .undef)
    return (.prim .valueTypeof [callback], some (.finalizer callback), s)
  if let some next := RegExpStartup.start name receiver args then return liftNext .regexp s next
  if let some next := ArrayCallbacks.start name receiver args then return liftNext .arrayCallbacks s next
  if let some next := ArrayConcat.start name receiver args then return liftNext .arrayConcat s next
  if let some next := ArrayPush.start name receiver args then return liftNext .arrayPush s next
  if let some next := ArraySequence.start name receiver args then return liftNext .arraySequence s next
  if let some next := ArraySlice.start name receiver args then return liftNext .arraySlice s next
  if let some next := ArrayFlat.start name receiver args then return liftNext .arrayFlat s next
  match name, args with
  | "%Object.assign%", _ =>
    return match ObjectAssign.start args with
    | some next => liftNext .objectAssign s next
    | none => (.unknown "unimplemented host function %Object.assign%", none, s)
  | "%Object.keys%", _ => return enumerate .keys name args s
  | "%Object.entries%", _ => return enumerate .entries name args s
  | "%Object.values%", _ => return enumerate .values name args s
  | "%Object.getOwnPropertyNames%", [v@(.handle _)] => return (.stringKeys v, some .ownNames, s)
  | "%Object.getOwnPropertySymbols%", [v@(.handle _)] => return (.ownKeyArray v true, some .forward, s)
  | IntrinsicName.reflectOwnKeys, [v@(.handle _)] => return (.ownKeyArray v false, some .forward, s)
  | "Object.prototype.hasOwnProperty", [.prim (.str k)] =>
    return match k.toString? with
    | some key => (.stringKeys receiver, some (.hasOwn key), s)
    | none => (.unknown "a property key contains an isolated UTF-16 surrogate", none, s)
  | IntrinsicName.mapPrototypeValues, _ => return (.prim .mapValues [receiver], some .forward, s)
  | IntrinsicName.mapIteratorPrototypeNext, _ => return (.prim .mapIteratorNext [receiver], some .forward, s)
  | IntrinsicName.iteratorPrototypeIterator, _ => return (.done receiver, none, s)
  | "Set.prototype.forEach", _ => return liftNext .setIteration s (SetMethods.start receiver args)
  | "Array.prototype.includes", _ =>
    return match ArrayIncludes.start receiver args with
    | some result => liftNext .arrayIncludes s result
    | none => (.unknown "unsupported Array.prototype.includes arguments", none, s)
  | _, _ =>
    let op ← ([
      ("%Object.create%", Prim.create), ("%Object.defineProperty%", Prim.defineProperty),
      ("%Object.getOwnPropertyDescriptor%", Prim.getOwnPropertyDescriptor),
      ("%Object.getPrototypeOf%", Prim.getPrototypeOf), (IntrinsicName.objectSetPrototypeOf, Prim.setPrototypeOf)
      ] : List _).lookup name
    return (.prim op args, some .forward, s)

def resume (pending : Pending) (msg : Told) (s : State) : Next :=
  match pending, msg with
  | .ownEnumeration p, _ => liftNext .ownEnumeration s (OwnEnumeration.resume p msg)
  | .objectAssign p, _ => liftNext .objectAssign s (ObjectAssign.resume p msg)
  | .promise p, .value v => promiseNext s (PromiseStartup.resume p v s.promises)
  | .promise p, .threw v => promiseNext s (PromiseStartup.threw p v s.promises)
  | .arrayCallbacks p, .value v => liftNext .arrayCallbacks s (ArrayCallbacks.resume p v)
  | .arrayConcat p, .value v => liftNext .arrayConcat s (ArrayConcat.resume p v)
  | .arrayFlat p, .value v => liftNext .arrayFlat s (ArrayFlat.resume p v)
  | .arrayIncludes p, .value v => liftNext .arrayIncludes s (ArrayIncludes.resume p (.value v))
  | .arrayPush p, .value v => liftNext .arrayPush s (ArrayPush.resume p v)
  | .arraySequence p, .value v => liftNext .arraySequence s (ArraySequence.resume p v)
  | .arraySlice p, .value v => liftNext .arraySlice s (ArraySlice.resume p v)
  | .regexp p, .value v => liftNext .regexp s (RegExpStartup.resume p v)
  | .setIteration p, .value v => liftNext .setIteration s (SetMethods.resume p (.value v))
  | .setIteration p, .setEntry entry => liftNext .setIteration s (SetMethods.resume p (.setEntry entry))
  | .objectFromConstructor, .value proto@(.handle _) =>
    (.newObject (some proto), some .forward, s)
  | .objectFromConstructor, .value (.host _) =>
    (.unknown "Object constructor has an unmodeled new-target prototype", none, s)
  | .objectFromConstructor, .value (.error ..) =>
    (.unknown "Object constructor has an unmodeled new-target prototype", none, s)
  | .objectFromConstructor, .value _ => (.newObject none, some .forward, s)
  | .finalizer callback, .value (.prim (.str "function")) =>
    (.done (.host (finalizerName s.finalizerCallbacks.size)), none,
      {s with finalizerCallbacks := s.finalizerCallbacks.push callback})
  | .finalizer _, .value _ => (.throw (.error .type "FinalizationRegistry callback is not a function"), none, s)
  | .ownNames, .keys names => (.prim (.sparseArray []) (names.map fun key => .prim (.str (JSString.text key))), some .forward, s)
  | .hasOwn key, .keys names => (.done (.prim (.bool (names.contains key))), none, s)
  | .forward, .value v => (.done v, none, s)
  | _, .threw v => (.throw v, none, s)
  | _, _ => (.unknown "unexpected response to an ECMAScript startup request", none, s)

end CoreJS.ECMAScriptStartup

end

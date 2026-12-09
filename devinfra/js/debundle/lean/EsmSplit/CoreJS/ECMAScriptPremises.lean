module

public import EsmSplit.CoreJS.HostProfile

@[expose] public section

namespace CoreJS.HostPremises

def intrinsicMethods (path : String) (keys : List String) : List (HostRef × HostValue) :=
  keys.map fun k => (.property (IntrinsicName.ofPath path) k, .identity (IntrinsicName.ofPath s!"{path}.{k}"))

def methods (owner : String) (keys : List String) : List (HostRef × HostValue) :=
  keys.map fun k => (.property owner k, .identity s!"{owner}.{k}")

-- Startup libraries can retain these identities before any exception is constructed.
def nativeErrors := NativeErrorKind.all.map NativeErrorKind.name

def typedArrays := IntegerViewKind.all.map IntegerViewKind.name

/-- The ECMAScript bindings observed during initialization. Window aliases
and host promises select from the same binding-to-value mapping. -/
def ecmascriptBindings : List (String × String) :=
  [("Object", IntrinsicName.object), ("Array", IntrinsicName.array), ("RegExp", IntrinsicName.regExp),
   ("Symbol", IntrinsicName.symbol), ("Iterator", "%Iterator%"), ("Math", IntrinsicName.math), ("Function", IntrinsicName.function), ("Error", "%Error%"), ("Promise", IntrinsicName.promise)] ++
  CollectionKind.all.map (fun k => (k.global, k.identity)) ++
  [("FinalizationRegistry", IntrinsicName.finalizationRegistry)] ++
  sameNames ["Date", "String", "Number", "Proxy", "parseFloat", "parseInt", "encodeURIComponent", "SuppressedError"] ++
  (typedArrays ++ nativeErrors).map (fun name => (name, IntrinsicName.ofPath name))

/-- Native Array prototype methods installed in the modeled realm. A callable
identity does not imply that its invocation is implemented. -/
def startupArrayMethods : List String :=
  arrayProtoMethods.map (IntrinsicName.prototypeMethod "Array.prototype")

def mapIteratorFunctions : List String :=
  [IntrinsicName.mapPrototypeValues, IntrinsicName.mapIteratorPrototypeNext, IntrinsicName.iteratorPrototypeIterator]

def ecmascript : HostPremises := Id.run do
  let types := fun (names : List String) => names.map fun n => (n, TypeofTag.function.text)
  return {
    typeofBindings := types ("BigInt" :: nativeErrors) ++ [("Reflect", "object")]
    typeofIdentities := [(IntrinsicName.math, "object"), (IntrinsicName.reflect, "object"), (IntrinsicName.stringPrototype, "object")] ++ types (mapIteratorFunctions ++ ["Proxy", "SuppressedError", IntrinsicName.finalizationRegistry, "%Error%", IntrinsicName.promise, "%Iterator%",
      IntrinsicName.reflectOwnKeys, "%Object.getOwnPropertySymbols%", "%Object.getOwnPropertyDescriptors%", IntrinsicName.objectSetPrototypeOf,
      IntrinsicName.promiseResolve, IntrinsicName.promiseReject, "%String.fromCodePoint%", IntrinsicName.stringPrototypeCodePointAt, IntrinsicName.stringPrototypeMatch, IntrinsicName.regExpPrototypeMatch, IntrinsicName.promisePrototypeThen, IntrinsicName.promisePrototypeCatch, "%Math.abs%", "%Math.clz32%", "%Math.floor%", "%Math.log%", "%Object.defineProperties%", "%Object.is%", "%Object.assign%",
      IntrinsicName.object, IntrinsicName.objectCreate, IntrinsicName.arrayIsArray, IntrinsicName.symbolFor,
      "Error.isError", "Error.prototype.toString"] ++ startupArrayMethods ++ (typedArrays ++ nativeErrors).map IntrinsicName.ofPath)
    refs := bindings (("Reflect", IntrinsicName.reflect) :: ecmascriptBindings) ++ intrinsicMethods "Reflect" ["ownKeys"] ++ intrinsicMethods "Symbol" ["for"] ++
      intrinsicMethods "Object" ["assign", "create", "defineProperty", "defineProperties", "is", "getOwnPropertyDescriptor", "getOwnPropertyDescriptors",
        "getOwnPropertyNames", "getOwnPropertySymbols", "getPrototypeOf", "setPrototypeOf", "keys", "values", "entries", "prototype"] ++
      intrinsicMethods "Array" ["isArray", "prototype"] ++ intrinsicMethods "Iterator" ["prototype"] ++
      intrinsicMethods "Error" ["prototype"] ++ intrinsicMethods "Function" ["prototype"] ++ intrinsicMethods "Promise" ["resolve", "reject"] ++
      methods "Symbol" ["match", "replace", "split", "isConcatSpreadable"] ++ methods "Date" ["now"] ++ intrinsicMethods "Math" ["abs", "clz32", "floor", "log", "max", "min", "random", "round"] ++
      [-- The standard Reflect object has no decorator extension. This row
       -- assumes the startup realm has not installed a polyfill.
       (.property IntrinsicName.reflect "decorate", .undef),
       (.property IntrinsicName.math "LN2", .number 0x3fe62e42fefa39ef),
       (.property "Number" "EPSILON", .number 0x3cb0000000000000),
       (.property "Number" "MIN_VALUE", .number 0x0000000000000001),
       (.property "Number" "MAX_VALUE", .number 0x7fefffffffffffff),
       (.property "Number" "NEGATIVE_INFINITY", .number 0xfff0000000000000),
       (.property "Number" "POSITIVE_INFINITY", .number 0x7ff0000000000000),
       (.property "Number" "NaN", .number 0x7ff8000000000000),
       (.property "Number" "MIN_SAFE_INTEGER", .number 0xc33fffffffffffff),
       (.property "Number" "MAX_SAFE_INTEGER", .number 0x433fffffffffffff),
       (.property "String" "fromCharCode", .identity (IntrinsicIdentity.staticMethod "String" "fromCharCode").handle),
       (.property "String" "prototype", .identity IntrinsicName.stringPrototype),
       (.property IntrinsicName.stringPrototype "codePointAt", .identity IntrinsicName.stringPrototypeCodePointAt),
       (.property "String" "fromCodePoint", .identity (IntrinsicIdentity.staticMethod "String" "fromCodePoint").handle),
       (.property "%String.fromCharCode%" "apply", .identity "Function.prototype.apply"),
       (.property IntrinsicName.object "toString", .identity IntrinsicName.functionPrototypeToString),
       (.property IntrinsicName.objectSetPrototypeOf "bind", .identity "Function.prototype.bind"),
       (.property IntrinsicName.objectSetPrototypeOf "length", .number 0x4000000000000000),
       (.property "%Object.assign%" "apply", .identity "Function.prototype.apply"),
       (.property IntrinsicName.arrayPrototypeSlice "call", .identity "Function.prototype.call"),
       (.property "Object.prototype.hasOwnProperty" "call", .identity "Function.prototype.call")] }

end CoreJS.HostPremises

end

module

@[expose] public section

/-! Stable host identity names used by CoreJS dispatch and host premises. -/

namespace CoreJS.IntrinsicName

/-- ECMA-262 intrinsic notation encloses the whole path, e.g. `%Object.assign%`.
Global binding names and keys in property observations have no delimiters. -/
def ofPath (path : String) : String := "%" ++ path ++ "%"

@[match_pattern] abbrev symbol : String := "%Symbol%"
@[match_pattern] abbrev symbolFor : String := "%Symbol.for%"
@[match_pattern] abbrev symbolKeyFor : String := "%Symbol.keyFor%"
@[match_pattern] abbrev array : String := "%Array%"
@[match_pattern] abbrev arrayIsArray : String := "%Array.isArray%"
@[match_pattern] abbrev regExp : String := "%RegExp%"
@[match_pattern] abbrev function : String := "%Function%"
@[match_pattern] abbrev object : String := "%Object%"
@[match_pattern] abbrev objectCreate : String := "%Object.create%"
@[match_pattern] abbrev objectDefineProperties : String := "%Object.defineProperties%"
@[match_pattern] abbrev objectFreeze : String := "%Object.freeze%"
@[match_pattern] abbrev objectGetOwnPropertyDescriptors : String := "%Object.getOwnPropertyDescriptors%"
@[match_pattern] abbrev objectGetOwnPropertySymbols : String := "%Object.getOwnPropertySymbols%"
@[match_pattern] abbrev throwTypeError : String := "%ThrowTypeError%"
@[match_pattern] abbrev math : String := "%Math%"
@[match_pattern] abbrev reflect : String := "%Reflect%"

@[match_pattern] abbrev arrayPrototypeJoin : String := "%Array.prototype.join%"
@[match_pattern] abbrev arrayPrototypeReverse : String := "%Array.prototype.reverse%"
@[match_pattern] abbrev arrayPrototypeSlice : String := "%Array.prototype.slice%"
@[match_pattern] abbrev finalizationRegistry : String := "%FinalizationRegistry%"
@[match_pattern] abbrev functionPrototypeToString : String := "%Function.prototype.toString%"
@[match_pattern] abbrev iteratorPrototypeIterator : String := "%Iterator.prototype[Symbol.iterator]%"
@[match_pattern] abbrev mapIteratorPrototypeNext : String := "%MapIteratorPrototype.next%"
@[match_pattern] abbrev mapPrototypeValues : String := "%Map.prototype.values%"
@[match_pattern] abbrev objectSetPrototypeOf : String := "%Object.setPrototypeOf%"
@[match_pattern] abbrev promise : String := "%Promise%"
@[match_pattern] abbrev promiseResolve : String := "%Promise.resolve%"
@[match_pattern] abbrev promiseReject : String := "%Promise.reject%"
@[match_pattern] abbrev promisePrototypeThen : String := "%Promise.prototype.then%"
@[match_pattern] abbrev promisePrototypeCatch : String := "%Promise.prototype.catch%"
@[match_pattern] abbrev promisePrototypeFinally : String := "%Promise.prototype.finally%"
@[match_pattern] abbrev reflectOwnKeys : String := "%Reflect.ownKeys%"
@[match_pattern] abbrev regExpPrototypeExec : String := "%RegExp.prototype.exec%"
@[match_pattern] abbrev regExpPrototypeTest : String := "%RegExp.prototype.test%"
@[match_pattern] abbrev regExpPrototypeMatch : String := "%RegExp.prototype[Symbol.match]%"
@[match_pattern] abbrev regExpPrototypeReplace : String := "%RegExp.prototype[Symbol.replace]%"
@[match_pattern] abbrev stringPrototype : String := "%String.prototype%"
@[match_pattern] abbrev stringPrototypeCodePointAt : String := "%String.prototype.codePointAt%"
@[match_pattern] abbrev stringPrototypeMatch : String := "%String.prototype.match%"
@[match_pattern] abbrev stringPrototypeReplace : String := "%String.prototype.replace%"
@[match_pattern] abbrev stringPrototypeSubstring : String := "%String.prototype.substring%"

/-- Encode a standard method's native function identity from its property
location. Older modeled members retain their existing host encodings until
their descriptors and dispatch are migrated together. -/
def prototypeMethod : String → String → String
  | "Array.prototype" => fun
    | "join" => arrayPrototypeJoin
    | "reverse" => arrayPrototypeReverse
    | "slice" => arrayPrototypeSlice
    | key => "Array.prototype" ++ "." ++ key
  | "Map.prototype" => fun
    | "values" => mapPrototypeValues
    | key => "Map.prototype" ++ "." ++ key
  | "Promise.prototype" => fun
    | "then" => promisePrototypeThen
    | "catch" => promisePrototypeCatch
    | "finally" => promisePrototypeFinally
    | key => "Promise.prototype" ++ "." ++ key
  | "RegExp.prototype" => fun
    | "exec" => regExpPrototypeExec
    | "test" => regExpPrototypeTest
    | key => "RegExp.prototype" ++ "." ++ key
  | "String.prototype" => fun
    | "codePointAt" => stringPrototypeCodePointAt
    | "match" => stringPrototypeMatch
    | "replace" => stringPrototypeReplace
    | "substring" => stringPrototypeSubstring
    | key => "String.prototype" ++ "." ++ key
  | owner => fun key => s!"{owner}.{key}"

end CoreJS.IntrinsicName

namespace CoreJS

/-- An identity in the realm, independent of a global binding or a property key.
`handle` is its encoding at the existing host-value and observation boundary.
See [ECMA-262, Well-Known Intrinsic Objects](https://tc39.es/ecma262/#sec-well-known-intrinsic-objects). -/
structure IntrinsicIdentity where
  handle : String
  deriving DecidableEq

namespace IntrinsicIdentity

def ofPath (path : String) : IntrinsicIdentity := ⟨IntrinsicName.ofPath path⟩
def math : IntrinsicIdentity := ⟨IntrinsicName.math⟩
def mathMin : IntrinsicIdentity := ofPath "Math.min"
def symbol : IntrinsicIdentity := ⟨IntrinsicName.symbol⟩
def function : IntrinsicIdentity := ⟨IntrinsicName.function⟩
def object : IntrinsicIdentity := ⟨IntrinsicName.object⟩
def array : IntrinsicIdentity := ⟨IntrinsicName.array⟩
def regExp : IntrinsicIdentity := ⟨IntrinsicName.regExp⟩

/-- Number.parseInt and Number.parseFloat are aliases of the respective global function
([ECMA-262](https://tc39.es/ecma262/#sec-number.parseint)). -/
def staticMethod (owner key : String) : IntrinsicIdentity :=
  if owner == "Number" && (key == "parseInt" || key == "parseFloat") then ⟨key⟩
  else ofPath s!"{owner}.{key}"

end IntrinsicIdentity
end CoreJS

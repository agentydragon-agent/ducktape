import EditorInit.Deployment
import EditorInit.ReactRoot
import EditorInit.Dom
import EditorInit.Listeners
import EditorInit.Text
import EsmSplit.CoreJS.HostErrors
import EsmSplit.CoreJS.ArrayMethods
import EsmSplit.CoreJS.ArrayIncludes
import EsmSplit.CoreJS.MessageChannels
import EsmSplit.CoreJS.SetMethods
import EsmSplit.CoreJS.TypedArrays
import EsmSplit.CoreJS.HostPromise

open CoreJS

namespace EditorInit

def promises : List HostPromise := [.standardGlobals, .importMetaAbsent "env"]

def memberReads : List (String × List String) :=
  [("intrinsic.Object", ["assign", "create", "defineProperty", "is", "getOwnPropertyDescriptor",
      "getOwnPropertyNames", "getPrototypeOf", "keys", "values", "prototype"]),
   ("intrinsic.Array", ["isArray", "prototype"])]

def pageBinding : String → Option String
  | "window" | "self" | "globalThis" => some "window"
  | "document" => some "document"
  | "location" => some "location"
  | "top" => some "window"
  | "navigator" => some "navigator"
  | "performance" => some "performance"
  | "Date" => some "Date"
  | "Math" => some "Math"
  | "Symbol" => some "intrinsic.Symbol"
  | "Object" => some "intrinsic.Object"
  | "Array" => some "intrinsic.Array"
  | "RegExp" => some "intrinsic.RegExp"
  | "Error" => some "%Error%"
  | "DOMException" => some "%DOMException%"
  | "Promise" => some "%Promise%"
  | "AbortController" => some "AbortController"
  | "requestAnimationFrame" => some "requestAnimationFrame"
  | name => if ["String", "Number", "Proxy", "reportError", "parseInt", "encodeURIComponent", "setTimeout", "clearTimeout", "queueMicrotask", "MessageChannel"].contains name ||
      (TypedArrays.Kind.ofName? name).isSome then some name
    else (CollectionKind.all.find? (fun k => k.global == name)).map CollectionKind.identity

def pageRead (deployment : Deployment) (r : HostRef) : Option HostValue := do
    match r with
    | .importMeta "env" => return .undef
    | .binding "devicePixelRatio" | .property "window" "devicePixelRatio" => return .number 0x3ff0000000000000
    | .property "Symbol" "replace" => return .identity "Symbol.replace"
    | .property "Symbol" "split" => return .identity "Symbol.split"
    | .property "Symbol" "isConcatSpreadable" => return .identity "Symbol.isConcatSpreadable"
    | .property "intrinsic.Symbol" "for" => return .identity "intrinsic.Symbol.for"
    | .property "Date" "now" => return .identity "Date.now"
    | .property "Math" "LN2" => return .number 0x3fe62e42fefa39ef
    | .property "Math" "PI" => return .number 0x400921fb54442d18
    | .property "Math" "clz32" => return .identity "Math.clz32"
    | .property "document" "getElementById" => return .identity "Document.prototype.getElementById"
    | .property "root" "nodeType" => return .number 0x3ff0000000000000
    | .property "document" "nodeType" => return .number 0x4022000000000000
    | .property "String.fromCharCode" "apply" | .property "intrinsic.Object.assign" "apply" =>
      return .identity "Function.prototype.apply"
    | .property "window" "event" => return .undef
    | .property "window" "EXCALIDRAW_EXPORT_SOURCE" => return .undef
    | .property "navigator" "clipboard" =>
      guard (← deployment.clipboard).available
      return .identity "clipboard"
    | .binding "HTMLCanvasElement" => return .identity "HTMLCanvasElement"
    | .property "HTMLCanvasElement" "prototype" => return .identity "HTMLCanvasElement.prototype"
    | .property "performance" "now" => return .identity "Performance.prototype.now"
    | .property "window" "top" => return .identity "window"
    | .property "root" "ownerDocument" => return .identity "document"
    | .binding n => return .identity (← pageBinding n)
    | .property owner key =>
      if owner == "window" && ["window","self","globalThis","document","location","navigator","Object","queueMicrotask","Promise","Error","DOMException","AbortController","requestAnimationFrame"].contains key then
        return .identity (← pageBinding key)
      if ["window","root","document"].contains owner && ["addEventListener","removeEventListener"].contains key then
        return .identity s!"EventTarget.prototype.{key}"
      if owner == "Object.prototype.hasOwnProperty" && key == "call" then
        return .identity "Function.prototype.call"
      guard (((memberReads.lookup owner).getD []).contains key)
      return .identity s!"{owner}.{key}"
    | .importMeta _ => none

structure Copy where
  target : WVal
  remaining : List WVal

structure CopyProperties extends Copy where
  source : WVal
  keys : List String

structure RegexRead where
  receiver : WVal
  input : JSString
  source : String := ""
  flags : String := ""

structure ApplyRead where
  fn : WVal
  thisArg : WVal
  arrayLike : WVal

structure ApplyItems extends ApplyRead where
  index : Nat
  length : Nat
  reversed : List WVal

/-- Object.keys and Object.values visit the same snapshot of own string keys.
Getters can change the enumerability or presence of a later key. -/
structure Enumeration where
  object : WVal
  values : Bool
  remaining : List String := []
  collected : List WVal := []

structure BoundFunction where
  identity : String
  target : WVal
  thisArg : WVal
  prefixArgs : List WVal
  name : JSString
  length : Nat

inductive Continuation where
  | enqueueMicrotask (handle : Nat)
  | listenerKind (receiver : WVal) (args : List WVal)
  | bindType (target thisArg : WVal) (prefixArgs : List WVal)
  | bindKeys (target thisArg : WVal) (prefixArgs : List WVal)
  | bindLength (target thisArg : WVal) (prefixArgs : List WVal)
  | bindName (target thisArg : WVal) (prefixArgs : List WVal) (length : Nat)
  | optionKind (receiver : WVal) (args : List WVal) (kind : String)
  | enumerateKeys (e : Enumeration)
  | enumerateDescriptor (e : Enumeration) (key : String)
  | enumerateEnumerable (e : Enumeration) (key : String)
  | enumerateValue (e : Enumeration)
  | traversal (p : ArrayMethods.Pending)
  | arrayIncludes (p : ArrayIncludes.Pending)
  | setIteration (p : SetMethods.Pending)
  | regexExec (read : RegexRead)
  | regexIndex (read : RegexRead)
  | regexSource (read : RegexRead)
  | regexFlag (read : RegexRead) (flag : Char) (rest : List Char)
  | applyLength (read : ApplyRead)
  | applyItem (items : ApplyItems)
  | forward
  | proxyType (target handler : WVal)
  | eventOptions (read : OptionsRead)
  | ownNames
  | hasOwn (key : String)
  | copyKeys (source : WVal) (copy : Copy)
  | descriptor (key : String) (copy : CopyProperties)
  | enumerable (key : String) (copy : CopyProperties)
  | read (key : String) (copy : CopyProperties)
  | written (copy : CopyProperties)

structure PageState where
  /-- Ordered calls shared with the browser recorder at synchronous module return. -/
  calls : Array String := #[]
  events : Events := {}
  dom : Dom.State := {}
  reactRoot : ReactRoot.State := {}
  memory : TypedArrays.Memory := { littleEndian := true }
  channels : MessageChannels.State := {}
  errorMessages : Array JSString := #[]
  microtasks : Array Nat := #[]
  randomConsumed : Nat := 0
  nowConsumed : Nat := 0
  arraySortsConsumed : Nat := 0
  imports : Array String := #[]
  /-- The supported Function.prototype.bind instances retain their original call target and arguments. -/
  boundFunctions : Array BoundFunction := #[]
  nextBoundFunction : Nat := 0
  /-- Each allocated proxy is distinct and keeps its target and handler alive. -/
  proxies : Array (WVal × WVal) := #[]
  /-- Outstanding primitive requests, including reentry through getters. -/
  pending : List Continuation := []

private def tracePortAssignment (s : PageState) (assignment : HostResult × MessageChannels.State) :
    HostResult × PageState :=
  let (result, channels) := assignment
  let calls := match result with
    | .ret _ => s.calls.push "onmessage"
    | _ => s.calls
  (result, { s with channels, calls })

private def propertyName (key : String) : WVal := .prim (.str key)

private def boundIdentity (id : Nat) : String := s!"CoreJS.boundFunction.{id}"

private def boundLength (value : WVal) (prefixLength : Nat) : Option Nat := do
  let .prim (.num n) := value | none
  if n.isInf then none else
  let limit := Float.ofNat 9007199254740991
  if n < -limit || n > limit then none else
  let remaining := max (0 : Int) (Num.truncInt n - Int.ofNat prefixLength)
  some remaining.toNat

private def boundDisplayName : WVal → JSString
  | .prim (.str name) => JSString.text "bound " ++ name
  | _ => JSString.text "bound "

private def boundFunctionProperty (state : PageState) (owner key : String) : Option WVal := do
  let bound ← state.boundFunctions.toList.find? (·.identity == owner)
  match key with
  | "name" => return .prim (.str bound.name)
  | "length" => return .prim (.num (Float.ofNat bound.length))
  | _ => none

/-- Object.assign snapshots each source's own keys, then rereads its descriptor,
gets the value and sets the target in order. Accessors may reenter the host or
delete a later key. CoreJS declines symbol keys crossing the host boundary. -/
private def copySources (target : WVal) (s : PageState) : List WVal → Request × PageState
  | [] => (.done target, s)
  | .prim .undef :: rest | .prim .null :: rest => copySources target s rest
  | source@(.handle _) :: rest =>
    (.keys source, {s with pending := .copyKeys source ⟨target, rest⟩ :: s.pending})
  | _ => (.unknown "Object.assign needs a modeled source object", s)

private def copyProperties (copy : CopyProperties) (s : PageState) : Request × PageState :=
  match copy.keys with
  | [] => copySources copy.target s copy.remaining
  | k :: rest =>
    (.prim .getOwnPropertyDescriptor [copy.source, propertyName k],
      {s with pending := .descriptor k {copy with keys := rest} :: s.pending})

private def eventRequest (s : PageState) (result : EventStep × Events) : Request × PageState :=
  let s := {s with events := result.2}
  match result.1 with
  | .finish request => (request, s)
  | .read r => (.get r.options (propertyName r.member), {s with pending := .eventOptions r :: s.pending})

/-- CreateListFromArrayLike reads length once and gets each indexed property in order. -/
private def applyItems (items : ApplyItems) (s : PageState) : Request × PageState :=
  if items.index == items.length then
    (.call items.fn items.thisArg items.reversed.reverse, {s with pending := .forward :: s.pending})
  else
    (.get items.arrayLike (propertyName (toString items.index)), {s with pending := .applyItem items :: s.pending})

private def addListener (s : PageState) (receiver : WVal) (args : List WVal) (kind : String)
    (option : Lean.Json) : Request × PageState :=
  let (step, events) := listenerCall (s.boundFunctions.toList.map (·.identity)) false receiver args s.events
  let events := if events.calls.size == s.events.calls.size then events
    else {events with arguments := events.arguments.push ⟨kind, option⟩}
  eventRequest s (step, events)

private def arrayStep (s : PageState) (result : ArrayMethods.Next) : Request × PageState :=
  match result.2 with
  | none => (result.1, s)
  | some p => (result.1, {s with pending := .traversal p :: s.pending})

private def arrayIncludesStep (s : PageState) (result : ArrayIncludes.Next) : Request × PageState :=
  match result.2 with
  | none => (result.1, s)
  | some p => (result.1, {s with pending := .arrayIncludes p :: s.pending})

private def setStep (s : PageState) (result : SetMethods.Next) : Request × PageState :=
  match result.2 with
  | none => (result.1, s)
  | some p => (result.1, {s with pending := .setIteration p :: s.pending})

private def enumerate (s : PageState) (e : Enumeration) : Request × PageState :=
  match e.remaining with
  | [] => (.prim (.sparseArray []) e.collected.reverse, {s with pending := .forward :: s.pending})
  | k :: rest =>
    (.prim .getOwnPropertyDescriptor [e.object, propertyName k],
      {s with pending := .enumerateDescriptor {e with remaining := rest} k :: s.pending})

private def regexFlags (read : RegexRead) (s : PageState) : List Char → Request × PageState
  | flag :: rest =>
    (.prim (.regExpGet (.flag flag)) [read.receiver], {s with pending := .regexFlag read flag rest :: s.pending})
  | [] =>
    match regexpSearch read.source read.flags read.input with
    | some result => (.done (.prim (.bool result)), s)
    | none => (.unknown "unsupported regular expression or input to RegExp.test", s)

/-- Min/max over numeric arguments. ECMAScript breaks ties at zero by sign.
A NaN result or a coercion requires behavior beyond the pinned numeric calls. -/
private def mathExtremum (maximum : Bool) (args : List Primitive) : HostResult :=
  let bound := Float.ofBits (if maximum then 0xfff0000000000000 else 0x7ff0000000000000)
  let result := args.foldlM (m := Option) (fun current arg => do
    let .num x := arg | none
    guard (!x.isNaN)
    let preferZero := x == 0 && current == 0 && ((x.toBits == 0) == maximum)
    return if preferZero || (if maximum then current < x else x < current) then x else current) bound
  match result with
  | some n => .ret (.num n)
  | none => .unknown "Math.min/max requires numeric arguments without NaN"

/-- Object.is compares primitive payloads using SameValue and preserves identity
for objects handed to the host. Opaque host values require a separate identity witness. -/
private def objectIs : WVal → WVal → Option Bool
  | .prim x, .prim y => (CoreJS.sameValue x.val y.val).toOption
  | .handle x, .handle y => some (x == y)
  | .handle _, .prim _ | .prim _, .handle _ => some false
  | _, _ => none

private def primitiveCall (fn : String) (args : List Primitive) : HostResult :=
  if fn == "Math.max" then mathExtremum true args else
  if fn == "Math.min" then mathExtremum false args else
  if fn != "String.fromCharCode" then .unknown s!"unimplemented host function {fn}" else
    match args.mapM (fun p => toNumber p.val) with
    | .ok ns => .ret (.str (JSString.ofUnits (ns.map (fun n => (Num.toUint32 n).toUInt16))))
    | .error (.error kind msg) => .error kind msg
    | .error (.unknown why) => .unknown why

private def sliceBound (length : Nat) (arg : Primitive) : Except Abort Nat := do
  let n ← toNumber arg.val
  if n.isInf then return if n < 0 then 0 else length
  let index := Num.truncInt n
  return if index < 0 then (Int.ofNat length + index).toNat else min length index.toNat

/-- Slice the original code units, including boundaries inside surrogate pairs. -/
private def stringSlice (text : JSString) (args : List Primitive) : Except Abort JSString := do
  let units := text.units
  let length := units.length
  let first ← sliceBound length (args.headD .undef)
  let last ← match args[1]?.getD .undef with
    | .undef => pure length
    | arg => sliceBound length arg
  return JSString.ofUnits ((units.drop first).take (last - first))

private def deploymentCall (deployment : Deployment) (fn : String) (self : Primitive)
    (args : List Primitive) (s : PageState) : HostResult × PageState :=
  match fn, self, args with
  | "import()", _, [.str specifier] =>
    match specifier.toString? with
    | some target => (.ret .undef, {s with imports := s.imports.push target})
    | none => (.unknown "ill-formed dynamic import specifier", s)
  | "Math.random", _, [] =>
    match deployment.random[s.randomConsumed]? with
    | some draw => (.ret (.num (Float.ofBits draw.bits)), {s with randomConsumed := s.randomConsumed + 1, calls := s.calls.push "Math.random"})
    | none => (.unknown "Math.random exhausted the deployment input", s)
  | "Number", _, [] => (.ret (.num 0.0), s)
  | "Number", _, first :: _ =>
    match toNumber first.val with
    | .ok n => (.ret (.num n), s)
    | .error (.error kind msg) => (.error kind msg, s)
    | .error (.unknown why) => (.unknown why, s)
  | "Math.clz32", _, args =>
    let value := match args with
      | [] => Except.ok (0.0 : Float)
      | arg :: _ => toNumber arg.val
    match value with
    | .ok n =>
      let word := Num.toUint32 n
      let leading := (List.range 32).foldl (fun count i =>
        if word < 2 ^ (31 - i) then count + 1 else count) 0
      (.ret (.num (Float.ofNat leading)), s)
    | .error (.error kind msg) => (.error kind msg, s)
    | .error (.unknown why) => (.unknown why, s)
  | "Number.prototype.toString", .num n, [.num radix] =>
    if radix == 36 then
      match deployment.random.find? (fun draw => draw.bits == n.toBits) with
      | some draw => (.ret (.str draw.radix36), s)
      | none => (.unknown "no radix-36 observation for these Number bits", s)
    else (.unknown "unsupported Number.toString radix", s)
  | "String.prototype.slice", .str text, args =>
    match stringSlice text args with
    | .ok value => (.ret (.str value), s)
    | .error (.error kind msg) => (.error kind msg, s)
    | .error (.unknown why) => (.unknown why, s)
  | _, _, _ =>
    (((stringSearch fn self args).orElse fun _ => asciiCase fn self args).getD (primitiveCall fn args), s)

def page (origin : String) (deployment : Deployment) : World where
  σ := PageState
  init := {}
  errorRealm := some .chromium
  hostRef := fun r s =>
    ((pageRead deployment r).map (·, s)).orElse fun _ => do
      if let .property owner key := r then
        if let some value := TypedArrays.read s.memory owner key then return (value, s)
        if let some value := MessageChannels.portRef s.channels owner key then
          return (value, {s with calls := s.calls.push key})
      (Dom.read s.dom r).map (·, s)
  hostSet := fun owner key value s =>
    match TypedArrays.write owner key value s.memory with
    | some (result, memory) => some (result, {s with memory})
    | none =>
      ((Dom.write s.dom owner key value).map fun (result, dom) => (result, {s with dom})).orElse fun _ =>
        match MessageChannels.setPrimitive s.channels owner key value with
        | some assignment => some (tracePortAssignment s assignment)
        | none => (ReactRoot.setExpandoPrimitive deployment s.reactRoot owner key value).map fun (result, reactRoot) =>
          (result, {s with reactRoot})
  hostSetHandle := fun owner key handle callable s =>
    match MessageChannels.setHandle s.channels owner key handle callable with
    | some assignment => some (tracePortAssignment s assignment)
    | none => (ReactRoot.setExpandoHandle deployment s.reactRoot owner key handle callable).map fun (result, reactRoot) =>
        (result, {s with reactRoot})
  hostGetValue := fun owner key s =>
    let text : Option String := match owner, key with
      | "window", "EXCALIDRAW_ASSET_PATH" => some "/"
      | "location", "origin" => some origin
      | "navigator", "platform" => deployment.navigator.map (·.platform)
      | "navigator", "userAgent" => deployment.navigator.map (·.userAgent)
      | _, _ => none
    ((text.map fun value => WVal.prim (.str value)).orElse fun _ =>
      (boundFunctionProperty s owner key).orElse fun _ =>
      ((MessageChannels.getHandler s.channels owner key).orElse fun _ => ReactRoot.getExpando deployment s.reactRoot owner key).orElse
        fun _ => HostErrors.read s.errorMessages owner key).map (·, s)
  globalTypeof := fun n s =>
    if n == "Worker" then deployment.workerType.map fun t => (.ret (.str t), s)
    else if ["window","self","globalThis","document","navigator","performance"].contains n then some (.ret (.str "object"), s)
    else if ["require", "DO_NOT_EXPORT_CRC", "Buffer", "define", "exports", "module", "global", "setImmediate",
        "__REACT_DEVTOOLS_GLOBAL_HOOK__"].contains n then
      some (.ret (.str "undefined"), s)
    else if ["Proxy", "reportError", "setTimeout", "clearTimeout", "queueMicrotask", "MessageChannel", "Error", "DOMException", "AbortController", "requestAnimationFrame", "Promise"].contains n ||
        CollectionKind.all.any (fun k => k.global == n) ||
        (TypedArrays.Kind.ofName? n).isSome then some (.ret (.str "function"), s)
    else (Dom.globalTypeof n).map fun value => (.ret (.str value), s)
  hostObject := fun name =>
    if name.startsWith "CoreJS.boundFunction." || ["window", "document", "root", "location", "navigator", "performance", "Math.clz32", "intrinsic.Object", "intrinsic.Object.assign",
        "%Promise%", "AbortController", "requestAnimationFrame", "Array.prototype.at"].contains name ||
        (CollectionKind.ofIdentity? name).isSome then
      some { identity := name }
    else ((MessageChannels.identity? name).orElse fun _ => Dom.hostObject name).orElse fun _ => HostErrors.identity? name
  hostTypeof := fun n =>
    if n.startsWith "CoreJS.boundFunction." || n.startsWith "callable proxy " || ["Proxy", "reportError", "setTimeout", "clearTimeout", "queueMicrotask", "MessageChannel",
        "%Promise%", "AbortController", "requestAnimationFrame", "Array.prototype.at", "Math.clz32", "Performance.prototype.now", "intrinsic.Object.is", "intrinsic.Object.assign", "Error.captureStackTrace", "Error.isError", "Error.prototype.toString",
        "get DOMException.prototype.code", "get DOMException.prototype.name", "get DOMException.prototype.message"].contains n || (TypedArrays.Kind.ofName? n).isSome || (CollectionKind.ofIdentity? n).isSome then some "function"
    else if ["window","document","root","navigator","performance"].contains n || n.startsWith "object proxy " ||
        ((MessageChannels.identity? n).isSome || (HostErrors.identity? n).isSome) then some "object"
    else Dom.hostTypeof n
  hostInObject := fun n => Dom.canObserveIn n || ["navigator", "clipboard", "HTMLCanvasElement.prototype"].contains n
  hostIn := fun owner key s =>
    if owner == "window" && ["top", "showOpenFilePicker", "ResizeObserver"].contains key then some (true, s)
    else ((deployment.clipboard.bind (·.has owner key)).orElse fun _ => Dom.inProperty s.dom owner key).map (·, s)
  step := deploymentCall deployment
  talk := fun msg s =>
    if let some (request, memory) := TypedArrays.talk msg s.memory then (request, {s with memory}) else
    if let some (request, dom) := Dom.talk msg s.dom then
      let calls := if dom.canvasImage.contexts.size != s.dom.canvasImage.contexts.size then
        s.calls.push "getContext" else s.calls
      (request, {s with dom, calls})
    else if let some (request, channels) := MessageChannels.talk msg s.channels then
      (request, {s with channels, calls := s.calls.push "MessageChannel"})
    else
    match msg with
    | .numbers _ => (.unknown "unexpected typed-array snapshot", s)
    | .setEntry entry =>
      match s.pending with
      | .setIteration p :: rest => setStep {s with pending := rest} (SetMethods.resume p (.setEntry entry))
      | _ => (.unknown "unexpected Set iteration entry", s)
    | .host "%Error%" _ [.prim (.str message)] false =>
      let (request, messages) := HostErrors.call s.errorMessages message
      (request, {s with errorMessages := messages})
    | .host "Function.prototype.bind" target args false =>
      match target with
      | .handle _ =>
        let thisArg := args.headD (.prim .undef)
        let prefixArgs := args.drop 1
        (.prim .valueTypeof [target], {s with pending := .bindType target thisArg prefixArgs :: s.pending})
      | _ => (.unknown "Function.prototype.bind requires an ordinary function handle", s)
    | .host "queueMicrotask" (.prim .undef) [.handle handle] false
    | .host "queueMicrotask" (.host "window") [.handle handle] false =>
      (.prim .valueTypeof [.handle handle], {s with pending := .enqueueMicrotask handle :: s.pending})
    | .host "intrinsic.Object.is" _ args false =>
      match objectIs (args.getD 0 (.prim .undef)) (args.getD 1 (.prim .undef)) with
      | some b => (.done (.prim (.bool b)), s)
      | none => (.unknown "Object.is requires known JavaScript identities", s)
    | .host "Date.now" _ [] false =>
      match deployment.now[s.nowConsumed]? with
      | none => (.unknown "Date.now exhausted the deployment input", s)
      | some ms => (.done (.prim (.num (Float.ofNat ms))), {s with nowConsumed := s.nowConsumed + 1, calls := s.calls.push "Date.now"})
    | .host "encodeURIComponent" _ [.prim (.str input)] false => (encodeComponent input, s)
    | .host "RegExp.prototype.test" self@(.handle _) [.prim (.str text)] false =>
      (.get self (propertyName "exec"), {s with pending := .regexExec ⟨self, text, "", ""⟩ :: s.pending})
    | .host "String.prototype.toLocaleUpperCase" (.prim (.str text)) [] false =>
      match asciiLocaleUpperCase text with
      | some upper => (.done (.prim (.str upper)), s)
      | none => (.unknown "toLocaleUpperCase requires locale-independent ASCII", s)
    | .host "String.prototype.toLocaleUpperCase" _ _ _ =>
      (.unknown "unsupported toLocaleUpperCase receiver or arguments", s)
    -- The pinned HTML installs this unique root before importing the module graph.
    -- DOM operations that could remove or rename it require a world transition.
    | .host "Document.prototype.getElementById" (.host "document") [.prim (.str key)] false =>
      if key == "root" then (.done (.host "root"), s)
      else (.unknown "document.getElementById queries another element", s)
    | .host "EventTarget.prototype.addEventListener" self args false =>
      (.prim .valueTypeof [args.getD 1 (.prim .undef)], {s with calls := s.calls.push "addEventListener", pending := .listenerKind self args :: s.pending})
    | .host "EventTarget.prototype.removeEventListener" self args false =>
      eventRequest {s with calls := s.calls.push "removeEventListener"}
        (listenerCall (s.boundFunctions.toList.map (·.identity)) true self args s.events)
    | .host "Proxy" _ [target@(.handle _), handler@(.handle _)] true =>
      (.prim .valueTypeof [target], {s with pending := .proxyType target handler :: s.pending})
    | .host "intrinsic.Object.assign" _ (dst@(.handle _) :: sources) false => copySources dst s sources
    -- The deployment checks String.prototype has no own Symbol.split before entry.
    -- The evaluator stops on writes it cannot model to the opaque String.prototype.
    | .host "String.prototype.split" receiver args false =>
      (.prim .stringSplit [receiver, args.headD (.prim .undef), args[1]?.getD (.prim .undef)],
        {s with pending := .forward :: s.pending})
    | .host "Set.prototype.forEach" receiver args false => setStep s (SetMethods.start receiver args)
    | .host "Array.prototype.sort" receiver (compareFn :: _) false =>
      match deployment.arraySorts[s.arraySortsConsumed]? with
      | some observation =>
        (.prim (.replayArraySort observation.property observation.keys observation.order) [receiver, compareFn],
          {s with pending := .forward :: s.pending, arraySortsConsumed := s.arraySortsConsumed + 1})
      | none => (.unknown "Array.sort has no deployment observation", s)
    | .host "Function.prototype.apply" fn [recv, list] false =>
      match list with
      | .prim .null | .prim .undef => (.call fn recv [], {s with pending := .forward :: s.pending})
      | .host _ | .handle _ =>
        (.get list (propertyName "length"), {s with pending := .applyLength ⟨fn, recv, list⟩ :: s.pending})
      | _ => (.unknown "unsupported apply argument list", s)
    | .host "Function.prototype.call" fn (thisArg :: args) false =>
      (.call fn thisArg args, {s with pending := .forward :: s.pending})
    | .host "Object.prototype.hasOwnProperty" self [(.prim (.str k))] false =>
      match k.toString? with
      | some key => (.keys self, {s with pending := .hasOwn key :: s.pending})
      | none => (.unknown "a property key contains an isolated UTF-16 surrogate", s)
    | .host "intrinsic.Object.keys" _ [v@(.handle _)] false =>
      (.keys v, {s with pending := .enumerateKeys {object := v, values := false} :: s.pending})
    | .host "intrinsic.Object.values" _ [v@(.handle _)] false =>
      (.keys v, {s with pending := .enumerateKeys {object := v, values := true} :: s.pending})
    | .host "intrinsic.Object.getOwnPropertyNames" _ [v@(.handle _)] false =>
      (.keys v, {s with pending := .ownNames :: s.pending})
    | .host fn self args false =>
      if let some bound := s.boundFunctions.toList.find? (·.identity == fn) then
        (.call bound.target bound.thisArg (bound.prefixArgs ++ args), {s with pending := .forward :: s.pending})
      else if fn.startsWith "CoreJS.boundFunction." then
        (.unknown "unknown bound function identity", s)
      else if fn == "Array.prototype.includes" then
        match ArrayIncludes.start self args with
        | some result => arrayIncludesStep s result
        | none => (.unknown "unsupported Array.prototype.includes arguments", s)
      else if let some result := ArrayMethods.start fn self args then arrayStep s result else
      match ([("intrinsic.Object.create", Prim.create),
              ("intrinsic.Object.defineProperty", Prim.defineProperty),
              ("intrinsic.Object.getOwnPropertyDescriptor", Prim.getOwnPropertyDescriptor),
              ("intrinsic.Object.getPrototypeOf", Prim.getPrototypeOf)] : List _).lookup fn with
      | some op => (.prim op args, {s with pending := .forward :: s.pending})
      | none => (.unknown s!"unimplemented host function {fn}", s)
    | .value v =>
      match s.pending with
      | .bindType target thisArg prefixArgs :: rest =>
        match v with
        | .prim (.str "function") =>
          (.keys target, {s with pending := .bindKeys target thisArg prefixArgs :: rest})
        | _ => (.unknown "Function.prototype.bind target is not a modeled ordinary function", s)
      | .bindLength target thisArg prefixArgs :: rest =>
        match boundLength v prefixArgs.length with
        | some length =>
          (.get target (propertyName "name"), {s with pending := .bindName target thisArg prefixArgs length :: rest})
        | none => (.unknown "Function.prototype.bind target has unsupported length metadata", s)
      | .bindName target thisArg prefixArgs length :: rest =>
        let identity := boundIdentity s.nextBoundFunction
        let bound : BoundFunction := {identity, target, thisArg, prefixArgs, name := boundDisplayName v, length}
        let state := {s with
          boundFunctions := s.boundFunctions.push bound,
          nextBoundFunction := s.nextBoundFunction + 1,
          pending := rest}
        (.done (.host identity), state)
      | .enqueueMicrotask handle :: rest =>
        let callable := match v with
          | .prim (.str kind) => kind == "function"
          | _ => false
        if callable then (.done (.prim .undef), {s with calls := s.calls.push "queueMicrotask", microtasks := s.microtasks.push handle, pending := rest})
        else (.unknown "queueMicrotask needs a callable", {s with pending := rest})
      | .listenerKind self args :: rest =>
        match v with
        | .prim (.str name) =>
          let s := {s with pending := rest}
          let kind := toString name
          match (args[2]? : Option WVal) with
          | none => addListener s self args kind (.str "omitted")
          | Option.some (WVal.prim Primitive.undef) => addListener s self args kind (.str "undefined")
          | Option.some (WVal.prim Primitive.null) => addListener s self args kind (.str "null")
          | Option.some (WVal.prim (Primitive.bool b)) => addListener s self args kind (.bool b)
          | Option.some option => (.prim .valueTypeof [option], {s with pending := .optionKind self args kind :: rest})
        | _ => (.unknown "invalid listener typeof result", s)
      | .optionKind self args kind :: rest =>
        match v with
        | .prim (.str name) => addListener {s with pending := rest} self args kind (.str (toString name))
        | _ => (.unknown "invalid options typeof result", s)
      | .enumerateDescriptor e k :: rest =>
        match v with
        | .prim .undef => enumerate {s with pending := rest} e
        | .handle _ => (.get v (propertyName "enumerable"), {s with pending := .enumerateEnumerable e k :: rest})
        | _ => (.unknown "invalid own property descriptor", s)
      | .enumerateEnumerable e k :: rest =>
        match v with
        | .prim (.bool false) => enumerate {s with pending := rest} e
        | .prim (.bool true) =>
          if e.values then (.get e.object (propertyName k), {s with pending := .enumerateValue e :: rest})
          else enumerate {s with pending := rest} {e with collected := propertyName k :: e.collected}
        | _ => (.unknown "invalid enumerable flag", s)
      | .enumerateValue e :: rest => enumerate {s with pending := rest} {e with collected := v :: e.collected}
      | .traversal p :: rest => arrayStep {s with pending := rest} (ArrayMethods.resume p v)
      | .arrayIncludes p :: rest => arrayIncludesStep {s with pending := rest} (ArrayIncludes.resume p (.value v))
      | .setIteration p :: rest => setStep {s with pending := rest} (SetMethods.resume p (.value v))
      | .regexExec r :: rest =>
        if v matches .host "RegExp.prototype.exec" then
          (.get r.receiver (propertyName "lastIndex"), {s with pending := .regexIndex r :: rest})
        else (.unknown "RegExp.test with a replaced exec", s)
      | .regexIndex r :: rest =>
        if (match v with | .prim (.num n) => n == 0 | _ => false) then
          (.prim (.regExpGet .source) [r.receiver], {s with pending := .regexSource r :: rest})
        else (.unknown "RegExp.test with a nonzero or nonnumeric lastIndex", s)
      | .regexSource r :: rest =>
        match v with
        | .prim (.str source) =>
          match source.toString? with
          | some source => regexFlags {r with source} {s with pending := rest} "dgimsuvy".toList
          | none => (.unknown "unpaired surrogate in RegExp source", s)
        | _ => (.unknown "missing RegExp source", s)
      | .regexFlag r flag flags :: rest =>
        match v with
        | .prim (.bool enabled) =>
          regexFlags {r with flags := if enabled then r.flags.push flag else r.flags} {s with pending := rest} flags
        | _ => (.unknown "invalid RegExp flag slot", s)
      | .applyLength r :: rest =>
        match v with
        | .prim (.num n) =>
          let length := n.toUInt64.toNat
          if n == Float.ofNat length && length ≤ 32768 then
            applyItems {toApplyRead := r, index := 0, length, reversed := []} {s with pending := rest}
          else (.unknown "unsupported apply argument count", s)
        | _ => (.unknown "unsupported apply length conversion", s)
      | .applyItem items :: rest =>
        applyItems {items with index := items.index + 1, reversed := v :: items.reversed} {s with pending := rest}
      | .eventOptions r :: rest => eventRequest {s with pending := rest} (r.resume v s.events)
      | .descriptor k copy :: rest =>
        match v with
        | .prim .undef => copyProperties copy {s with pending := rest}
        | .handle _ => (.get v (propertyName "enumerable"), {s with pending := .enumerable k copy :: rest})
        | _ => (.unknown "invalid own property descriptor", s)
      | .enumerable k copy :: rest =>
        match v with
        | .prim (.bool false) => copyProperties copy {s with pending := rest}
        | .prim (.bool true) => (.get copy.source (propertyName k), {s with pending := .read k copy :: rest})
        | _ => (.unknown "invalid descriptor enumerability", s)
      | .read k copy :: rest =>
        (.set copy.target (propertyName k) v, {s with pending := .written copy :: rest})
      | .written copy :: rest => copyProperties copy {s with pending := rest}
      | .forward :: rest => (.done v, {s with pending := rest})
      | .proxyType target handler :: rest =>
        match v with
        | .prim (.str ty) =>
          let tag := if ty == "function" then "callable proxy" else "object proxy"
          (.done (.host s!"{tag} {s.proxies.size}"), {s with pending := rest, proxies := s.proxies.push (target, handler)})
        | _ => (.unknown "typeof returned a non-string", s)
      | _ => (.unknown "unexpected host response", s)
    | .keys keys =>
      match s.pending with
      | .bindKeys target thisArg prefixArgs :: rest =>
        if ["prototype", "name", "length"].all keys.contains then
          (.get target (propertyName "length"), {s with pending := .bindLength target thisArg prefixArgs :: rest})
        else (.unknown "Function.prototype.bind requires an ordinary function with own prototype, name, and length", s)
      | .enumerateKeys e :: rest => enumerate {s with pending := rest} {e with remaining := keys}
      | .hasOwn k :: rest => (.done (.prim (.bool (keys.contains k))), {s with pending := rest})
      | .copyKeys source copy :: rest =>
        copyProperties {toCopy := copy, source, keys} {s with pending := rest}
      | .ownNames :: rest =>
        (.prim (.sparseArray []) (keys.map propertyName), {s with pending := .forward :: rest})
      | _ => (.unknown "unexpected host keys", s)
    | .threw v =>
      match s.pending with
      | _ :: rest => (.throw v, {s with pending := rest})
      | [] => (.unknown "unexpected host throw", s)
    | .run code part .. => (.unknown s!"opaque unit {code}, part {part}", s)
    | .host fn .. => (.unknown s!"unimplemented host constructor {fn}", s)

private theorem stable {origin deployment ref value} (read : pageRead deployment ref = some value) :
    (page origin deployment).StableRead ref value := by
  intro s
  simp [page, read]

/-- The evaluated page is among the worlds admitted by the two CLI promises.
In particular these host reads stay stable across every host continuation. -/
theorem page_satisfies (origin : String) (deployment : Deployment) : HostPromise.Worlds promises (page origin deployment) := by
  intro p hp
  simp only [promises, List.mem_cons, List.not_mem_nil, or_false] at hp
  rcases hp with rfl | rfl
  · refine ⟨⟨stable (by rfl), fun _ => stable (by rfl)⟩, ⟨stable (by rfl), fun _ => stable (by rfl)⟩, ?_⟩
    intro k _
    cases k <;> exact stable (by rfl)
  · exact stable (by rfl)

end EditorInit

module

public import EditorInit.PageReads
public import EditorInit.ReactRoot
public import EditorInit.BoundFunctions
public import EditorInit.Dom
public import EditorInit.HostErrors
public import EditorInit.Listeners
public import EsmSplit.CoreJS.NativePrimitiveCalls
public import EsmSplit.CoreJS.ApplyArrayLike
public import EsmSplit.CoreJS.MessageChannels
public import EsmSplit.CoreJS.TypedArrays
public import EsmSplit.CoreJS.WindowMutation
public import EsmSplit.CoreJS.WindowStorage
public import EsmSplit.CoreJS.HostPromise

public import EsmSplit.CoreJS.ECMAScriptStartup

public section

open CoreJS
open CoreJS.NativePrimitiveCalls

namespace EditorInit

inductive Continuation where
  | ecmascript (pending : ECMAScriptStartup.Pending)
  | enqueueMicrotask (handle : Nat)
  | listenerKind (receiver : WVal) (args : List WVal)
  | bind (pending : BoundFunctions.Pending)
  | optionKind (receiver : WVal) (args : List WVal) (kind : String)
  | apply (pending : ApplyArrayLike.Pending)
  | forward
  | mutation (pending : WindowMutation.Pending)
  | proxyType (target handler : WVal)
  | eventOptions (read : OptionsRead)

structure WindowSlot where
  value : WVal
  type : TypeofTag

structure PageState where
  /-- Ordered calls shared with the browser recorder at synchronous module return. -/
  calls : Array String := #[]
  events : Events := {}
  dom : Dom.State := {}
  reactRoot : ReactRoot.State := {}
  windowSlots : List (String × WindowSlot) := []
  storage : WindowStorage.State := {}
  memory : TypedArrays.Memory := { littleEndian := true }
  channels : MessageChannels.State := {}
  errorMessages : Array JSString := #[]
  microtasks : Array Nat := #[]
  randomConsumed : Nat := 0
  nowConsumed : Nat := 0
  performanceNowConsumed : Nat := 0
  mutations : WindowMutation.State := {}
  ecmascript : ECMAScriptStartup.State := {}
  arraySortsConsumed : Nat := 0
  imports : Array String := #[]
  /-- The supported Function.prototype.bind instances retain their original call target and arguments. -/
  boundFunctions : BoundFunctions.State := {}
  /-- Each allocated proxy is distinct and keeps its target and handler alive. -/
  proxies : Array (WVal × WVal) := #[]
  /-- Outstanding primitive requests, including reentry through getters. -/
  pending : List Continuation := []

def tracePortAssignment (s : PageState) (assignment : HostResult × MessageChannels.State) :
    HostResult × PageState :=
  let (result, channels) := assignment
  let calls := match result with
    | .ret _ => s.calls.push "onmessage"
    | _ => s.calls
  (result, { s with channels, calls })

def propertyName (key : String) : WVal := .prim (.str key)

def bindStep (s : PageState) (next : BoundFunctions.Next) : Request × PageState :=
  let (request, pending, boundFunctions) := next
  (request, {s with boundFunctions, pending := pending.toList.map .bind ++ s.pending})

def continueWith {α : Type} (wrap : α → Continuation) (s : PageState)
    (next : Request × Option α) : Request × PageState :=
  match next.2 with
  | none => (next.1, s)
  | some pending => (next.1, {s with pending := wrap pending :: s.pending})

def mutationStep (s : PageState) (next : WindowMutation.Next) : Request × PageState :=
  let (request, pending, mutations) := next
  continueWith .mutation {s with mutations} (request, pending)

def ecmascriptStep (s : PageState) (next : ECMAScriptStartup.Next) : Request × PageState :=
  let (request, pending, ecmascript) := next
  continueWith .ecmascript {s with ecmascript} (request, pending)

def eventRequest (s : PageState) (result : EventStep × Events) : Request × PageState :=
  let s := {s with events := result.2}
  match result.1 with
  | .finish request => (request, s)
  | .read r => (.get r.options (propertyName r.member), {s with pending := .eventOptions r :: s.pending})

def addListener (s : PageState) (receiver : WVal) (args : List WVal) (kind : String)
    (option : Lean.Json) : Request × PageState :=
  let (step, events) := listenerCall (BoundFunctions.identities s.boundFunctions) false receiver args s.events
  let events := if events.calls.size == s.events.calls.size then events
    else {events with arguments := events.arguments.push ⟨kind, option⟩}
  eventRequest s (step, events)

/-- Object.is compares primitive payloads using SameValue and preserves identity
for objects handed to the host. Opaque host values require a separate identity witness. -/
def objectIs : WVal → WVal → Option Bool
  | .prim x, .prim y => (CoreJS.sameValue x.val y.val).toOption
  | .handle x, .handle y => some (x == y)
  | .handle _, .prim _ | .prim _, .handle _ => some false
  | _, _ => none

def deploymentCall (deployment : Deployment) (fn : String) (self : Primitive)
    (args : List Primitive) (s : PageState) : HostResult × PageState :=
  match fn, self, args with
  | "import()", _, [.str specifier] =>
    match specifier.toString? with
    | some target => (.ret .undef, {s with imports := s.imports.push target})
    | none => (.unknown "ill-formed dynamic import specifier", s)
  | "%Math.random%", _, [] =>
    match deployment.random[s.randomConsumed]? with
    | some draw => (.ret (.num (Float.ofBits draw.bits)), {s with randomConsumed := s.randomConsumed + 1, calls := s.calls.push "Math.random"})
    | none => (.unknown "Math.random exhausted the deployment input", s)
  | "Number.prototype.toString", .num n, [.num radix] =>
    if radix == 36 then
      match deployment.random.find? (fun draw => draw.bits == n.toBits) with
      | some draw => (.ret (.str draw.radix36), s)
      | none => (.unknown "no radix-36 observation for these Number bits", s)
    else (.unknown "unsupported Number.toString radix", s)
  | _, _, _ =>
    let logTwo := some (Float.ofBits 0x3fe62e42fefa39ef) -- Pinned Chromium observation.
    ((primitiveCall fn self args logTwo).getD (.unknown s!"unimplemented host function {fn}"), s)

/-- The diagnostic deployment can expose application data slots, including the
optional polyfill global. Known host properties cannot be assigned through this route. -/
def isWindowSlot (deployment : Deployment) (owner key : String) : Bool :=
  owner == "window" && (key.startsWith "__" || key == "global") &&
    deployment.initiallyAbsentWindowSlots.contains key &&
    (pageRead deployment (.property owner key)).isNone

def putWindowSlot (s : PageState) (key : String) (slot : WindowSlot) : HostResult × PageState :=
  (.ret .undef, {s with windowSlots := (key, slot) :: s.windowSlots.filter (·.1 != key)})

def primitiveSlot (value : Primitive) : WindowSlot :=
  ⟨.prim value, match value with
    | .undef => .undefined
    | .null => .object
    | .bool _ => .boolean
    | .num _ => .number
    | .str _ => .string⟩

/-- Identities created by the participating models have one shared type and
equality classification. Pinned builtin identities come from startupFacts. -/
def dynamicOrdinaryType? (name : String) : Option String :=
  if ECMAScriptStartup.isResolver name || BoundFunctions.isIdentity name then some TypeofTag.function.text
  else if ECMAScriptStartup.isFinalizer name || WindowMutation.isObject name ||
      ["root", "performance.timing"].contains name then some TypeofTag.object.text
  else none

def resumeShared (msg : Told) (s : PageState) : Option (Request × PageState) :=
  match msg, s.pending with
  | .value _, .ecmascript p :: rest
  | .threw _, .ecmascript p :: rest
  | .keys _, .ecmascript p :: rest
  | .setEntry _, .ecmascript p :: rest =>
    some (ecmascriptStep {s with pending := rest} (ECMAScriptStartup.resume p msg s.ecmascript))
  | .value v, .mutation p :: rest =>
    some (mutationStep {s with pending := rest} (WindowMutation.resume p v s.mutations))
  | _, _ => none

@[expose] def basePage (origin : String) (deployment : Deployment) : World where
  σ := PageState
  init :=
    let snapshot := List.map fun (k, v) => (JSString.text k, JSString.text v)
    let storage : WindowStorage.State := {
      localStorage := deployment.localStorage.map snapshot
      sessionStorage := deployment.sessionStorage.map snapshot }
    { storage }
  errorRealm := some .chromium
  hostRef := fun r s =>
    ((embeddingRead deployment r).map (·, s)).orElse fun _ => do
      if let .property owner key := r then
        if let some value := s.ecmascript.ref owner key then return (value, s)
        if let some value := s.mutations.ref owner key then return (value, s)
        if let some value := WindowPerformance.ref deployment.performance owner key then return (value, s)
        if let some value := TypedArrays.read s.memory owner key then return (value, s)
        if let some value := MessageChannels.portRef s.channels owner key then
          return (value, {s with calls := s.calls.push key})
      (Dom.read s.dom r).map (·, s)
  integerElement := fun backing index s => TypedArrays.element s.memory backing index
  hostSet := fun owner key value s =>
    if let some (result, mutations) := s.mutations.write owner key value then
      some (result, {s with mutations})
    else if isWindowSlot deployment owner key then some (putWindowSlot s key (primitiveSlot value)) else
    match TypedArrays.write owner key value s.memory with
    | some (result, memory) => some (result, {s with memory})
    | none =>
      ((Dom.write s.dom owner key value).map fun (result, dom) => (result, {s with dom})).orElse fun _ =>
        match MessageChannels.setPrimitive s.channels owner key value with
        | some assignment => some (tracePortAssignment s assignment)
        | none => (ReactRoot.setExpandoPrimitive deployment s.reactRoot owner key value).map fun (result, reactRoot) =>
          (result, {s with reactRoot})
  hostSetHandle := fun owner key handle callable s =>
    if isWindowSlot deployment owner key then some (putWindowSlot s key ⟨.handle handle, if callable then .function else .object⟩) else
    match MessageChannels.setHandle s.channels owner key handle callable with
    | some assignment => some (tracePortAssignment s assignment)
    | none => (ReactRoot.setExpandoHandle deployment s.reactRoot owner key handle callable).map fun (result, reactRoot) =>
        (result, {s with reactRoot})
  hostGetValue := fun owner key s =>
    if isWindowSlot deployment owner key then some (((s.windowSlots.lookup key).map (·.value)).getD (.prim .undef), s) else
    ((s.mutations.read owner key).map (·, s)).orElse fun _ =>
    ((WindowPerformance.read deployment.performance owner key).map (·, s)).orElse fun _ =>
    let text : Option String := match owner, key with
      | "window", "EXCALIDRAW_ASSET_PATH" => some "/"
      | "location", "origin" => some origin
      | "navigator", "product" => some "Gecko"
      | "document", "cookie" => deployment.documentCookie
      | IntrinsicName.objectSetPrototypeOf, "name" => some "setPrototypeOf"
      | "navigator", "platform" => deployment.navigator.map NavigatorData.platform
      | "navigator", "userAgent" => deployment.navigator.map NavigatorData.userAgent
      | _, _ => none
    ((text.map fun value => WVal.prim (.str value)).orElse fun _ =>
      (BoundFunctions.read s.boundFunctions owner key).orElse fun _ =>
      ((MessageChannels.getHandler s.channels owner key).orElse fun _ => ReactRoot.getExpando deployment s.reactRoot owner key).orElse
        fun _ => HostErrors.read s.errorMessages owner key).map (·, s)
  globalTypeof := fun n s =>
    let type :=
      if n == "Worker" then deployment.workerType
      else if isWindowSlot deployment "window" n then
        some (((s.windowSlots.lookup n).map WindowSlot.type).getD TypeofTag.undefined).text
      else if ["require", "DO_NOT_EXPORT_CRC", "Buffer", "define", "exports", "module", "global",
          "setImmediate", "openDatabase", "MozWebSocket", "__REACT_DEVTOOLS_GLOBAL_HOOK__"].contains n then some "undefined"
      else Dom.globalTypeof n
    type.map fun t => (.ret (.str t), s)
  hostObject := fun name =>
    (startupFacts.ordinaryObject? name).orElse fun _ =>
      if (dynamicOrdinaryType? name).isSome then some {identity := name}
      else if (CollectionKind.ofIdentity? name).isSome then some {identity := name}
      else
        ((MessageChannels.identity? name).orElse fun _ => Dom.hostObject name).orElse fun _ =>
          HostErrors.identity? name
  hostTypeof := fun name =>
    (dynamicOrdinaryType? name).orElse fun _ =>
      if name.startsWith "callable proxy " || name == "Error.captureStackTrace" ||
          (errorRealmConstructor? name).isSome then some TypeofTag.function.text
      else if name.startsWith "object proxy " || (MessageChannels.identity? name).isSome ||
          (HostErrors.identity? name).isSome then some TypeofTag.object.text
      else Dom.hostTypeof name
  hostInObject := fun n => Dom.canObserveIn n || ["navigator", "clipboard", "HTMLCanvasElement.prototype", "localStorage", "sessionStorage"].contains n
  hostIn := fun owner key s =>
    if isWindowSlot deployment owner key then some ((s.windowSlots.lookup key).isSome, s)
    else if owner == "window" && ["top", "showOpenFilePicker", "ResizeObserver"].contains key then some (true, s)
    else if WindowStorage.owners.contains owner && WindowStorage.methods.contains key then some (true, s)
    else ((deployment.clipboard.bind (·.has owner key)).orElse fun _ => Dom.inProperty s.dom owner key).map (·, s)
  step := deploymentCall deployment
  talk := fun msg s =>
    if let some (request, memory) := TypedArrays.talk msg s.memory then
      let s := {s with memory}
      match request with
      | .newIntegerView .. => (request, {s with pending := .forward :: s.pending})
      | _ => (request, s)
    else
    if let some (request, dom) := Dom.talk msg s.dom then
      let calls := if dom.canvasImage.contexts.size != s.dom.canvasImage.contexts.size then
        s.calls.push "getContext" else s.calls
      (request, {s with dom, calls})
    else if let some (request, channels) := MessageChannels.talk msg s.channels then
      (request, {s with channels, calls := s.calls.push "MessageChannel"})
    else if let some resumed := resumeShared msg s then resumed
    else
    match msg with
    | .numbers _ => (.unknown "unexpected typed-array snapshot", s)
    | .setEntry _ => (.unknown "unexpected Set iteration entry", s)
    | .host "%Error%" _ [.prim (.str message)] false =>
      let (request, messages) := HostErrors.call s.errorMessages message
      (request, {s with errorMessages := messages})
    | .host "Function.prototype.bind" target args false =>
      bindStep s (BoundFunctions.start s.boundFunctions target args)
    | .host "queueMicrotask" (.prim .undef) [.handle handle] false
    | .host "queueMicrotask" (.host "window") [.handle handle] false =>
      (.prim .valueTypeof [.handle handle], {s with pending := .enqueueMicrotask handle :: s.pending})
    | .host "%TypedArray%" _ _ _ =>
      (.throw (.error .type "TypedArray is not directly constructible"), s)
    | .host IntrinsicName.functionPrototypeToString (.host "%Object%") _ false =>
      (.done (.prim (.str "function Object() { [native code] }")), s)
    | .host IntrinsicName.functionPrototypeToString (.host "fetch") _ false =>
      (.done (.prim (.str "function fetch() { [native code] }")), s)
    | .host "%Object.is%" _ args false =>
      match objectIs (args.getD 0 (.prim .undef)) (args.getD 1 (.prim .undef)) with
      | some b => (.done (.prim (.bool b)), s)
      | none => (.unknown "Object.is requires known JavaScript identities", s)
    | .host "Performance.prototype.now" (.host "performance") _ false =>
      match WindowPerformance.now deployment.performance s.performanceNowConsumed with
      | none => (.unknown "performance.now exhausted the deployment input", s)
      | some ms =>
        let next := { s with
          performanceNowConsumed := s.performanceNowConsumed + 1
          calls := s.calls.push "performance.now" }
        (.done (.prim (.num ms)), next)
    | .host "Date.now" _ [] false =>
      match deployment.now[s.nowConsumed]? with
      | none => (.unknown "Date.now exhausted the deployment input", s)
      | some ms => (.done (.prim (.num (Float.ofNat ms))), {s with nowConsumed := s.nowConsumed + 1, calls := s.calls.push "Date.now"})
    | .host "encodeURIComponent" _ [.prim (.str input)] false => (encodeComponent input, s)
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
        (listenerCall (BoundFunctions.identities s.boundFunctions) true self args s.events)
    | .host "Proxy" _ [target@(.handle _), handler@(.handle _)] true =>
      (.prim .valueTypeof [target], {s with pending := .proxyType target handler :: s.pending})
    -- The deployment checks String.prototype has no own Symbol.split before entry.
    -- The evaluator stops on writes it cannot model to the opaque String.prototype.
    | .host "String.prototype.split" receiver args false =>
      (.prim .stringSplit [receiver, args.headD (.prim .undef), args[1]?.getD (.prim .undef)],
        {s with pending := .forward :: s.pending})
    | .host "Array.prototype.sort" receiver (compareFn :: _) false =>
      match deployment.arraySorts[s.arraySortsConsumed]? with
      | some observation =>
        (.prim (.replayArraySort observation.property observation.keys observation.order) [receiver, compareFn],
          {s with pending := .forward :: s.pending, arraySortsConsumed := s.arraySortsConsumed + 1})
      | none => (.prim .sortNumericTuples [receiver, compareFn], {s with pending := .forward :: s.pending})
    | .host "Function.prototype.apply" target [thisArg, arrayLike] false =>
      let hostCallable := fun name =>
        ["%Object.assign%", "%String.fromCharCode%"].contains name ||
          (BoundFunctions.identities s.boundFunctions).contains name
      continueWith .apply s (ApplyArrayLike.start hostCallable target thisArg arrayLike)
    | .host "Function.prototype.call" fn (thisArg :: args) false =>
      (.call fn thisArg args, {s with pending := .forward :: s.pending})
    | .host fn self args construct =>
      if let some next := ECMAScriptStartup.start fn self args construct s.ecmascript then
        ecmascriptStep s next
      else if let some next := WindowMutation.start fn self args construct s.mutations then
        mutationStep s next
      else if construct then (.unknown s!"unimplemented host constructor {fn}", s)
      else
        if let some (request, storage) := WindowStorage.call fn self args s.storage then
          (request, {s with storage})
        else if let some request := BoundFunctions.call? s.boundFunctions fn args then
          (request, {s with pending := .forward :: s.pending})
        else if BoundFunctions.isIdentity fn then
          (.unknown "unknown bound function identity", s)
        else (.unknown s!"unimplemented host function {fn}", s)
    | .value v =>
      match s.pending with
      | .bind pending :: rest =>
        bindStep {s with pending := rest} (BoundFunctions.resume s.boundFunctions pending (.value v))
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
      | .apply pending :: rest =>
        continueWith .apply {s with pending := rest} (ApplyArrayLike.resume pending (.value v))
      | .eventOptions r :: rest => eventRequest {s with pending := rest} (r.resume v s.events)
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
      | .bind pending :: rest =>
        bindStep {s with pending := rest} (BoundFunctions.resume s.boundFunctions pending (.keys keys))
      | _ => (.unknown "unexpected host keys", s)
    | .threw v =>
      match s.pending with
      | .apply pending :: rest =>
        continueWith .apply {s with pending := rest} (ApplyArrayLike.resume pending (.threw v))
      | .bind pending :: rest =>
        bindStep {s with pending := rest} (BoundFunctions.resume s.boundFunctions pending (.threw v))
      | _ :: rest => (.throw v, {s with pending := rest})
      | [] => (.unknown "unexpected host throw", s)
    | .run code part .. => (.unknown s!"opaque unit {code}, part {part}", s)

@[expose] def page (origin : String) (deployment : Deployment) : World :=
  startupFacts.specialize (basePage origin deployment)

/-- Discharge a single lookup in this deployment model. This uses the page's
declared binding data; the browser integration checks it independently. -/
def nativeCollectionAt? (origin : String) (deployment : Deployment) (k : CollectionKind)
    (t : (page origin deployment).σ) :
    Option (PLift ((page origin deployment).hostRef (.binding k.global) t = some (.identity k.identity, t))) :=
  if h : startupFacts.refs.lookup (.binding k.global) = some (.identity k.identity) then
    some ⟨by simp [page, HostPremises.specialize, h]⟩
  else none

def pageEvidence (origin : String) (deployment : Deployment) :
    Except String (PLift (HostPromise.Worlds promises (page origin deployment))) :=
  HostPromise.admitObservations (startupFacts.satisfied_specialize (basePage origin deployment)) promises

end EditorInit

end

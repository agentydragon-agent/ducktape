module

public import Operations.Reference
public import EsmSplit.CoreJS.Runtime.ECMAScript.ArrayBuffer
public import EsmSplit.CoreJS.Runtime.ECMAScript.DataView
public import EsmSplit.CoreJS.Runtime.ECMAScript.Function.NativeSource

@[expose] public section

namespace EsmSplit.Approaches.Operations

open CoreJS

/-- Only these exact reads can supply additional constructor identities.
Measuring a global property never grants its same-named binding, or vice versa. -/
inductive VmConstructor where
  | dataView
  | arrayBuffer
  deriving DecidableEq

def VmConstructor.all : List VmConstructor := [.dataView, .arrayBuffer]

def VmConstructor.key : VmConstructor → String
  | .dataView => "DataView"
  | .arrayBuffer => "ArrayBuffer"

def VmConstructor.identity (c : VmConstructor) : String := IntrinsicName.ofPath c.key

def VmConstructor.ref (c : VmConstructor) : HostRef :=
  match c with
  | .dataView => .property "globalThis" c.key
  | .arrayBuffer => .binding c.key

/-- Record only that exact read and the identity of its result. -/
def withVmConstructors (base : World) (measured : List VmConstructor) : World :=
  { base with
    hostRef := fun ref state =>
      match measured.find? (fun c => c.ref == ref) with
      | some c => some (.identity c.identity, state)
      | none => base.hostRef ref state
    hostTypeof := fun name =>
      if measured.any (fun c => c.identity == name) then some "function" else base.hostTypeof name
    hostObject := fun name =>
      if measured.any (fun c => c.identity == name) then some { identity := name, observedConstructor := true } else base.hostObject name }

structure MethodTag where
  own : Bool
  ordinaryCallable : Bool

structure NodeObservations where
  globals : List VmConstructor
  dataViewPrototypeTag : Bool := false
  weakMapTag : Bool
  tags : List (NativeSource.Receiver × MethodTag)
  inheritedCall : Bool
  weakMapToString : Bool
  extraSources : List NativeSource.Receiver

def NodeObservations.sources (o : NodeObservations) : List NativeSource.Receiver :=
  .hasOwnProperty :: o.extraSources

def installTags (base : World) (tags : List (NativeSource.Receiver × MethodTag)) : World :=
  tags.foldl (fun w (r, tag) =>
    NativeSource.withFunctionTag w r.identity tag.own tag.ordinaryCallable) base

/-- Tag and inherited method observations refine independent operations on the
same host state. No tag observation authorizes a source or a method lookup. -/
def NodeObservations.install (o : NodeObservations) (base : World) : World :=
  let base := withVmConstructors base o.globals
  let tagged := if o.weakMapTag then NativeSource.withWeakMapTag base o.weakMapToString else base
  let tagged := installTags tagged o.tags
  { base with
    hostObject := tagged.hostObject
    hostRef := if o.inheritedCall then (NativeSource.withToStringCall base).hostRef else base.hostRef }

def NodeObservations.world (o : NodeObservations) (base : World) : World :=
  NativeSource.world (o.install base) o.sources

/-- A stable ambient type does not supply a property read. In the isolated
VM, reject writes that could introduce an inherited binding, even if a
later deletion would restore the original observation. Retain the id of
the explicit promise that supplied the row. -/
def nodeVmTypeofGuards (ps : List HostPromise) : List (PropertyKey × String) :=
  ps.flatMap fun
    | .observations id facts => facts.typeofBindings.filterMap fun
      | (name, .undefined) => some (.str name, id)
      | _ => none
    | _ => []

/-- A canonical name alone supplies no object. Check the slot in this
realm and, for a view, the entire window against the live backing store. -/
def NodeObservations.liveStorage (o : NodeObservations) (s : ECMAScriptStartup.RealmState)
    (name : String) : Bool :=
  o.globals.contains .arrayBuffer &&
    ((TypedArrays.backing? s.memory name).isSome ||
     (o.globals.contains .dataView &&
       ((DataView.lookup s.dataViews name).bind (·.storage s.memory)).isSome))

/-- Object(value) on a live storage object preserves its identity. This
case does not implement construction or primitive conversion. -/
def NodeObservations.storageIdentity (o : NodeObservations) (s : ECMAScriptStartup.RealmState)
    (msg : Told) : Option String := do
  let .host fn _ [.host name] false := msg | none
  guard (fn == IntrinsicName.object && o.liveStorage s name)
  return name

/-- Fresh intrinsic windows inherit the measured descriptor. Prototype
changes and property definitions are unsupported; failed strict writes
do not invalidate the evidence. -/
def NodeObservations.viewTag (o : NodeObservations) (s : ECMAScriptStartup.RealmState)
    (name : String) : Option DataViewTag := do
  guard (o.globals.contains .arrayBuffer && o.globals.contains .dataView)
  let v ← DataView.lookup s.dataViews name
  let _ ← v.storage s.memory
  return if o.dataViewPrototypeTag then .present else .unobserved

/-- Object.prototype.toString reads the inherited string verbatim on a
live, non-proxy view. No fallback brand can be inferred from its name.
Method lookup and Function.prototype.call still use their own evidence. -/
def NodeObservations.viewToString (o : NodeObservations) (s : ECMAScriptStartup.RealmState)
    (msg : Told) : Option WVal := do
  let .host fn (.host name) [] false := msg | none
  guard (fn == Object.prototypeToStringHandle)
  let .present ← o.viewTag s name | none
  return .prim (.str "[object DataView]")

/-- The isolated VM uses its own native observations and compilation
permission. Reference startup still requires both ambient promises. -/
def nodeVmBase (ps : List HostPromise) (o : NodeObservations) : World :=
  let base := referenceWorld ps none true
  let enabled := o.globals.contains .arrayBuffer
  let dataView := enabled && o.globals.contains .dataView
  let object := fun name => (enabled && ArrayBuffer.isObject name) || (dataView && DataView.isObject name)
  let method := fun name => dataView && (name == DataView.getter || name == DataView.setter)
  { base with
    absentRootKeys := base.absentRootKeys ++ nodeVmTypeofGuards ps
    dataViewTag := fun name s => o.viewTag s name
    hostObject := fun name =>
      if object name || method name then some { identity := name } else base.hostObject name
    hostTypeof := fun name =>
      if object name then some "object" else if method name then some "function" else base.hostTypeof name
    hostRef := fun ref (s : ECMAScriptStartup.RealmState) =>
      if let some value := (if dataView then DataView.ref s.dataViews s.memory ref else none) then
        some (value, s)
      else if enabled then
        ((ArrayBuffer.ref s.memory ref).map (·, s)).orElse fun _ => base.hostRef ref s
      else base.hostRef ref s
    talk := fun msg (s : ECMAScriptStartup.RealmState) =>
      if let some name := o.storageIdentity s msg then (.done (.host name), s) else
      if let some result := o.viewToString s msg then (.done result, s) else
      match if dataView then DataView.talk msg s.dataViews s.memory else none with
      | some (reply, dataViews, memory) => (reply, {s with dataViews, memory})
      | none =>
        match if enabled then ArrayBuffer.talk msg s.memory else none with
        | some (reply, memory) => (reply, {s with memory})
        | none => base.talk msg s }

/-- The CLI rejects a measured binding that contradicts a type guard.
Keep the guard effective even for a world built directly from observations. -/
def VmConstructor.conflicts (c : VmConstructor) (ps : List HostPromise) : Bool :=
  match c.ref with
  | .binding key => (nodeVmTypeofGuards ps).any (·.1 == .str key)
  | _ => false

def NodeObservations.guarded (o : NodeObservations) (ps : List HostPromise) : NodeObservations :=
  { o with globals := o.globals.filter fun c => !c.conflicts ps }

def nodeVmWorld (ps : List HostPromise) (o : NodeObservations) : World :=
  let effective := o.guarded ps
  effective.world (nodeVmBase ps effective)

end EsmSplit.Approaches.Operations

end

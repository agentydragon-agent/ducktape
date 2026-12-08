module

public import EsmSplit.CoreJS.DetachedCanvasImage
public import EsmSplit.CoreJS.Value

public section

/-! An opt-in model of [Document.createElement](https://dom.spec.whatwg.org/#dom-document-createelement),
[inline style objects](https://drafts.csswg.org/cssom/#dom-elementcssinlinestyle-style), and
[AbortController construction](https://dom.spec.whatwg.org/#dom-abortcontroller-abortcontroller).
The deployment supplies the observed Window, Document, and inline-style members. -/

namespace CoreJS.DOM

/-- A presence observation alone does not identify a Window property's value.
An interface observation supplies the unreplaced Web IDL interface object through
both the ambient binding and the Window property.
[Web IDL interface objects](https://webidl.spec.whatwg.org/#interface-object) -/
inductive WindowMember where
  | presence (present : Bool)
  | interfaceObject
  deriving BEq

structure Features where
  window : List (String × WindowMember) := []
  document : List (String × Bool) := []
  inlineStyle : List (String × Bool) := []
  /-- The observed `Element.prototype.replaceChildren` method. -/
  nativeReplaceChildren : Bool := false

private def hasInterface (features : Features) (name : String) : Bool :=
  features.window.lookup name == some .interfaceObject

structure State where
  /-- Each div and its style share an allocation index. -/
  divCount : Nat := 0
  canvasImage : DetachedCanvasImage.State := {}
  abortControllers : Nat := 0

def elementName (id : Nat) : String := s!"dom.element.{id}"
def styleName (id : Nat) : String := s!"dom.style.{id}"

private def hostFunction (features : Features) (name : String) : Bool :=
  hasInterface features name || (features.nativeReplaceChildren && name == "Element.prototype.replaceChildren")

def hostObject (features : Features) (name : String) : Option HostObjectIdentity :=
  if hostFunction features name || (hasInterface features "Element" && name == "Element.prototype") ||
      name.startsWith "dom.abortController." || name.startsWith "dom.element." || name.startsWith "dom.style." then
    some { identity := name }
  else DetachedCanvasImage.hostObject name

def hostTypeof (features : Features) (name : String) : Option String :=
  if hostFunction features name then some "function"
  else (DetachedCanvasImage.hostTypeof name).orElse fun _ =>
    if (hostObject features name).isSome then some "object" else none

def globalTypeof (features : Features) (name : String) : Option String := do
  guard (hasInterface features name)
  return "function"

def read (features : Features) (state : State) (ref : HostRef) : Option HostValue :=
  (DetachedCanvasImage.read state.canvasImage ref).orElse fun _ => do
    match ref with
    | .binding key | .property "window" key =>
      guard (hasInterface features key)
      return .identity key
    | .property "Element" "prototype" =>
      guard (hasInterface features "Element")
      return .identity "Element.prototype"
    | .property "Element.prototype" "replaceChildren" =>
      guard features.nativeReplaceChildren
      return .identity "Element.prototype.replaceChildren"
    | .property "document" key =>
      guard (features.document.lookup key == some false)
      return .undef
    | .property owner "style" =>
      let id ← (List.range state.divCount).find? (fun id => owner == elementName id)
      return .identity (styleName id)
    | _ => none

/-- Unknown members and styles that have not been allocated leave the probe unanswered. -/
def inProperty (features : Features) (state : State) (owner key : String) : Option Bool :=
  if owner == "window" then (features.window.lookup key).map fun
    | .presence present => present
    | .interfaceObject => true
  else if owner == "document" then features.document.lookup key
  else if (List.range state.divCount).any (fun id => owner == styleName id) then features.inlineStyle.lookup key
  else DetachedCanvasImage.inProperty state.canvasImage owner key

/-- Classification can name an allocated style before its ID is known to CoreJS;
`inProperty` still rejects unallocated identities. -/
def canObserveIn (owner : String) : Bool :=
  owner == "window" || owner == "document" || owner.startsWith "dom.style." ||
    DetachedCanvasImage.canObserveIn owner

/-- Delegate writes to images allocated by this document. -/
def write (state : State) (owner key : String) (value : Primitive) : Option (HostResult × State) :=
  (DetachedCanvasImage.write state.canvasImage owner key value).map fun (result, canvasImage) =>
    (result, {state with canvasImage})

def talk (message : Told) (state : State) : Option (Request × State) :=
  match message with
  | .host "AbortController" (.host "AbortController") [] true =>
    some (.done (.host s!"dom.abortController.{state.abortControllers}"),
      {state with abortControllers := state.abortControllers + 1})
  | .host "Document.prototype.createElement" (.host "document") [.prim (.str tag)] false =>
    if tag == "div" then
      some (.done (.host (elementName state.divCount)), {state with divCount := state.divCount + 1})
    else canvasImage
  | _ => canvasImage
where
  canvasImage := (DetachedCanvasImage.talk message state.canvasImage).map fun (request, next) =>
    (request, {state with canvasImage := next})

end CoreJS.DOM

end

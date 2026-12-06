import EditorInit.Deployment
import EditorInit.CanvasImage
import EsmSplit.CoreJS.Value

/-! The DOM observations used by the pinned editor's synchronous startup.
Each `createElement("div")` allocates a distinct element and style identity.
Only the measured capability and CSS style property keys are answered. -/

open CoreJS

namespace EditorInit.Dom

structure State where
  /-- IDs of elements allocated by this page world. Their paired styles use the same IDs. -/
  elements : List Nat := []
  canvasImage : CanvasImage.State := {}
  abortControllers : Nat := 0
  /-- The fiber object assigned to the root by React.createRoot. -/
  rootContainer : Option (Nat × Bool) := none
  /-- Plain data properties installed by React's event listener setup. -/
  rootListening : Option Primitive := none
  documentListening : Option Primitive := none

/-- React derives these keys from its first two Math.random samples. The
deployment supplies each sample's exact Number.toString(36) spelling. -/
def reactContainerKey (deployment : Deployment) : Option String := do
  let draw ← deployment.random[0]?
  return "__reactContainer$" ++ (draw.radix36.drop 2).toString

def reactListeningKey (deployment : Deployment) : Option String := do
  let draw ← deployment.random[1]?
  return "_reactListening" ++ (draw.radix36.drop 2).toString

/-- Only the own data properties observed on the root and document at the
synchronous return from the pinned main module are handled here. -/
def getExpando (deployment : Deployment) (state : State) (owner key : String) : Option WVal := do
  if owner == "root" && some key == reactContainerKey deployment then
    return (state.rootContainer.map fun (handle, _) => WVal.handle handle).getD (.prim .undef)
  if some key == reactListeningKey deployment then
    if owner == "root" then return .prim ((state.rootListening).getD .undef)
    if owner == "document" then return .prim ((state.documentListening).getD .undef)
  none

def setExpandoPrimitive (deployment : Deployment) (state : State) (owner key : String)
    (value : Primitive) : Option (HostResult × State) := do
  guard (some key == reactListeningKey deployment)
  if owner == "root" then return (.ret .undef, {state with rootListening := some value})
  if owner == "document" then return (.ret .undef, {state with documentListening := some value})
  none

def setExpandoHandle (deployment : Deployment) (state : State) (owner key : String)
    (handle : Nat) (callable : Bool) : Option (HostResult × State) := do
  guard (owner == "root" && some key == reactContainerKey deployment)
  return (.ret .undef, {state with rootContainer := some (handle, callable)})

def elementName (id : Nat) : String := s!"dom.element.{id}"
def styleName (id : Nat) : String := s!"dom.style.{id}"

private def hostFunction (name : String) : Bool :=
  ["Element", "Element.prototype.replaceChildren",
    "AnimationEvent", "TransitionEvent"].contains name

def hostObject (name : String) : Option HostObjectIdentity :=
  if hostFunction name || name == "Element.prototype" || name.startsWith "dom.abortController." || name.startsWith "dom.element." || name.startsWith "dom.style." then
    some { identity := name }
  else CanvasImage.hostObject name

def hostTypeof (name : String) : Option String :=
  if hostFunction name then some "function"
  else (CanvasImage.hostTypeof name).orElse fun _ =>
    if (hostObject name).isSome then some "object" else none

def globalTypeof (name : String) : Option String :=
  if ["Element", "AnimationEvent", "TransitionEvent"].contains name then some "function" else none

def read (state : State) (ref : HostRef) : Option HostValue :=
  (CanvasImage.read state.canvasImage ref).orElse fun _ =>
    match ref with
    | .binding "Element" | .property "window" "Element" => some (.identity "Element")
    | .property "Element" "prototype" => some (.identity "Element.prototype")
    | .property "Element.prototype" "replaceChildren" => some (.identity "Element.prototype.replaceChildren")
    | .property "document" "documentMode" => some .undef
    | .binding "AnimationEvent" | .property "window" "AnimationEvent" =>
      some (.identity "AnimationEvent")
    | .binding "TransitionEvent" | .property "window" "TransitionEvent" =>
      some (.identity "TransitionEvent")
    | .property owner "style" => do
      let id ← state.elements.find? (fun id => owner == elementName id)
      some (.identity (styleName id))
    | _ => none

/-- A `false` is an observed absence, not a fallback for an unrecognized key. -/
def inProperty (state : State) (owner key : String) : Option Bool :=
  if owner == "window" then
    if ["AnimationEvent", "TransitionEvent", "CompositionEvent", "TextEvent"].contains key then some true
    else if key == "netscape" then some false
    else none
  else if owner == "document" then
    if key == "oninput" then some true
    else if ["ontouchend", "documentMode"].contains key then some false
    else none
  else if state.elements.any (fun id => owner == styleName id) then
    match key with
    | "animation" | "WebkitAnimation" | "transition" | "WebkitTransition" => some true
    | "MozAnimation" | "MozTransition" => some false
    | _ => none
  else CanvasImage.inProperty state.canvasImage owner key

/-- Classification can name an allocated style before its ID is known to CoreJS;
`inProperty` still rejects identities absent from `State.elements`. -/
def canObserveIn (owner : String) : Bool :=
  owner == "window" || owner == "document" || owner.startsWith "dom.style." ||
    CanvasImage.canObserveIn owner

/-- The pinned detached images receive data URLs before returning from the entry.
The stored string is the content attribute as observed by getAttribute. -/
def write (state : State) (owner key : String) (value : Primitive) : Option (HostResult × State) :=
  (CanvasImage.write state.canvasImage owner key value).map fun (result, canvasImage) =>
    (result, {state with canvasImage})

def talk (message : Told) (state : State) : Option (Request × State) :=
  match message with
  | .host "AbortController" (.host "AbortController") [] true =>
    some (.done (.host s!"dom.abortController.{state.abortControllers}"),
      {state with abortControllers := state.abortControllers + 1})
  | .host "Document.prototype.createElement" (.host "document") [.prim (.str tag)] false =>
    if tag == "div" then
      let id := state.elements.length
      some (.done (.host (elementName id)), { state with elements := id :: state.elements })
    else
      (CanvasImage.talk message state.canvasImage).map fun (request, canvasImage) =>
        (request, {state with canvasImage})
  | .host "HTMLCanvasElement.prototype.getContext" .. =>
    (CanvasImage.talk message state.canvasImage).map fun (request, canvasImage) =>
      (request, {state with canvasImage})
  | .host "Document.prototype.createElement" _ _ _ =>
    some (.unknown "document.createElement requires a supported tag on the document", state)
  | _ => none

end EditorInit.Dom

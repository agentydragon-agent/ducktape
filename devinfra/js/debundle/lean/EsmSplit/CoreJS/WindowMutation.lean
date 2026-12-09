module

public import EsmSplit.CoreJS.Value

@[expose] public section

/-! The synchronous part of Text and MutationObserver for a Window.
Text nodes are distinct, data writes convert primitive values to DOMString,
and character-data registrations are retained. Delivery is outside the model. -/

namespace CoreJS.WindowMutation

structure State where
  callbacks : Array WVal := #[]
  textNodes : Array JSString := #[]
  observations : List (String × String) := []

inductive Pending where
  | callback (value : WVal)
  | option (observer target : String) (options : WVal) (key : String) (rest : List String)

abbrev Next := Request × Option Pending × State

def observerName (index : Nat) : String := s!"dom.mutationObserver.{index}"

def textNodeName (index : Nat) : String := s!"dom.textNode.{index}"

def State.ownsObserver (s : State) (name : String) : Bool :=
  (List.range s.callbacks.size).any (fun n => observerName n == name)

def State.textNodeIndex (s : State) (name : String) : Option Nat :=
  (List.range s.textNodes.size).find? (fun n => textNodeName n == name)

def isObject (name : String) : Bool :=
  name.startsWith "dom.mutationObserver." || name.startsWith "dom.textNode."

def State.ref (s : State) (owner key : String) : Option HostValue := do
  guard (key == "observe" && s.ownsObserver owner)
  return .identity "MutationObserver.prototype.observe"

def State.read (s : State) (owner key : String) : Option WVal := do
  guard (key == "data")
  let index ← s.textNodeIndex owner
  return .prim (.str (← s.textNodes[index]?))

def State.write (s : State) (owner key : String) (value : Primitive) : Option (HostResult × State) := do
  guard (key == "data")
  let index ← s.textNodeIndex owner
  return match toStr value.val with
  | .ok text => (.ret .undef, {s with textNodes := s.textNodes.set! index text})
  | .error _ => (.unknown "unsupported Text.data string conversion", s)

def start (name : String) (receiver : WVal) (args : List WVal) (construct : Bool) (s : State) : Option Next :=
  match name, receiver, args, construct with
  | "MutationObserver", .host "MutationObserver", _, true =>
    let callback := args.headD (.prim .undef)
    some (.prim .valueTypeof [callback], some (.callback callback), s)
  | "Document.prototype.createTextNode", .host "document", .prim (.str text) :: _, false =>
    some (.done (.host (textNodeName s.textNodes.size)), none, {s with textNodes := s.textNodes.push text})
  | "MutationObserver.prototype.observe", .host observer, [.host target, options@(.handle _)], false =>
    if s.ownsObserver observer && (s.textNodeIndex target).isSome then
      let keys := ["attributeOldValue", "attributes", "characterData", "characterDataOldValue", "childList", "subtree"]
      some (.get options (.prim (.str "attributeFilter")), some (.option observer target options "attributeFilter" keys), s)
    else some (.unknown "MutationObserver.observe requires a modeled observer and text node", none, s)
  | _, _, _, _ => none

def resume (pending : Pending) (value : WVal) (s : State) : Next :=
  match pending with
  | .callback callback =>
    match value with
    | .prim (.str "function") =>
      (.done (.host (observerName s.callbacks.size)), none, {s with callbacks := s.callbacks.push callback})
    | _ => (.throw (.error .type "MutationObserver callback is not a function"), none, s)
  | .option observer target options key keys =>
    let supported := match key, value with
      | "characterData", .prim (.bool true) => true
      | _, .prim .undef => key != "characterData"
      | _, _ => false
    if !supported then (.unknown "MutationObserver requires characterData-only options", none, s)
    else match keys with
    | [] => (.done (.prim .undef), none, {s with observations := (observer, target) :: s.observations})
    | key :: keys => (.get options (.prim (.str key)), some (.option observer target options key keys), s)

end CoreJS.WindowMutation

end

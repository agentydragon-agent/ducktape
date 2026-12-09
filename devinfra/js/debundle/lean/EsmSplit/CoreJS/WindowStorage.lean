module

public import EsmSplit.CoreJS.Value

@[expose] public section

/-! Synchronous Web Storage calls for a Window with supplied storage areas.
A missing snapshot leaves contents unknown. Quota, access exceptions, and
storage events in other documents are outside this model. -/

namespace CoreJS.WindowStorage

abbrev Area := List (JSString × JSString)

structure State where
  localStorage : Option Area := none
  sessionStorage : Option Area := none

def owners : List String := ["localStorage", "sessionStorage"]

def methods : List String := ["getItem", "setItem", "removeItem"]

def identity (key : String) : String := s!"Storage.prototype.{key}"

def recognizes (name : String) : Bool :=
  owners.contains name || methods.any (fun key => identity key == name)

def call (name : String) (receiver : WVal) (args : List WVal) (s : State) : Option (Request × State) := do
  let method ← methods.find? (fun key => name == identity key)
  let .host owner := receiver | return (.throw (.error .type "incompatible Storage receiver"), s)
  unless owners.contains owner do return (.unknown "unsupported Storage receiver", s)
  let isLocal := owner == "localStorage"
  let store := if isLocal then s.localStorage else s.sessionStorage
  let some entries := store | return (.unknown "Storage call requires an explicit snapshot", s)
  let text := fun value : WVal => match value with
    | .prim p => (toStr p.val).toOption
    | _ => none
  let key :: args := args | return (.throw (.error .type "missing Storage key"), s)
  let some key := text key | return (.unknown "Storage key needs a modeled DOMString conversion", s)
  if method == "getItem" then
    return (.done (.prim ((entries.lookup key).map Primitive.str |>.getD .null)), s)
  let remaining := entries.filter (·.1 != key)
  let put := fun entries => if isLocal then {s with localStorage := some entries}
    else {s with sessionStorage := some entries}
  if method == "removeItem" then
    return (.done (.prim .undef), put remaining)
  let value :: _ := args | return (.throw (.error .type "missing Storage value"), s)
  let some value := text value | return (.unknown "Storage value needs a modeled DOMString conversion", s)
  let next := if (entries.lookup key).isSome then entries.map (fun pair => if pair.1 == key then (key, value) else pair)
    else entries ++ [(key, value)]
  return (.done (.prim .undef), put next)

end CoreJS.WindowStorage

end

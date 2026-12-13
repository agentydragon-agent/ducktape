module

public import EsmSplit.CoreJS.World

public section

namespace EsmSplit.Approaches.Operations.FreshGlobal

open CoreJS

/-- In the fresh ECMAScript reference realm no standard global or inherited
Object.prototype name has this form. In particular, exclude the legacy
double-underscore suffix names such as __proto__. -/
def eligible (key : String) : Bool :=
  key != "globalThis" && key.startsWith "__" && !key.endsWith "_" &&
    (key.drop 2).toString.toList.all fun c => c.isAlphanum || c == '_'

private inductive Slot where
  | prim (value : Primitive)
  | handle (id : Nat) (callable : Bool)

private def Slot.value : Slot → WVal
  | .prim p => .prim p
  | .handle id _ => .handle id

/-- The evaluator supplies callability when handing an object to the host. -/
private def Slot.tag : Slot → String
  | .prim .undef => "undefined"
  | .prim .null => "object"
  | .prim (.num _) => "number"
  | .prim (.bigint _) => "bigint"
  | .prim (.bool _) => "boolean"
  | .prim (.str _) => "string"
  | .handle _ callable => if callable then "function" else "object"

private abbrev Slots := List (String × Slot)

/-- Bare identifiers use HostValue, which cannot name a handed object.
A missing binding must not yield the value of a present undefined slot. -/
private def binding : Option Slot → Option HostValue
  | some (.prim .undef) => some .undef
  | some (.prim (.num n)) => some (.number n.toBits)
  | _ => none

private def store (slots : Slots) (key : String) (value : Slot) : Slots :=
  (key, value) :: slots.filter (fun p => p.1 != key)

private def owns (keys : List String) (owner key : String) : Bool :=
  owner == "globalThis" && eligible key && keys.contains key

/-- Select a fresh startup witness, never a stable read promise. Keep the
ordinary host conversation and a separate table of own data properties.
Only the evaluator can supply a handle. A handed object stays live across
host calls; an explicit undefined write still creates the property. -/
def world (base : World) (keys : List String) : World where
  σ := base.σ × Slots
  init := (base.init, [])
  sealed := base.sealed
  absentRootKeys := keys.map (fun key => (.str key, "fresh global prototype:" ++ key)) ++ base.absentRootKeys
  errorRealm := base.errorRealm
  step := fun f t args s => let (v, next) := base.step f t args s.1; (v, next, s.2)
  talk := fun msg s => let (v, next) := base.talk msg s.1; (v, next, s.2)
  integerElement := fun a n s => base.integerElement a n s.1
  errorInstance := fun owner s => base.errorInstance owner s.1
  globalTypeof := fun name s =>
    if name == "globalThis" then some (.ret (.str "object"), s)
    else if owns keys "globalThis" name then
      some (.ret (.str (JSString.text (((s.2.lookup name).map Slot.tag).getD "undefined"))), s)
    else (base.globalTypeof name s.1).map fun (v, next) => (v, next, s.2)
  hostObject := fun name =>
    if name == "globalThis" then some { identity := name } else base.hostObject name
  hostTypeof := fun name => if name == "globalThis" then some "object" else base.hostTypeof name
  hostRef := fun ref s =>
    match ref with
    | .binding "globalThis" | .property "globalThis" "globalThis" => some (.identity "globalThis", s)
    | .binding name =>
      if owns keys "globalThis" name then (binding (s.2.lookup name)).map (·, s)
      else (base.hostRef ref s.1).map fun (v, next) => (v, next, s.2)
    | .property owner key =>
      if owns keys owner key then none
      else (base.hostRef ref s.1).map fun (v, next) => (v, next, s.2)
    | _ => (base.hostRef ref s.1).map fun (v, next) => (v, next, s.2)
  hostGetValue := fun owner key s =>
    if owns keys owner key then some (((s.2.lookup key).map Slot.value).getD (.prim .undef), s)
    else (base.hostGetValue owner key s.1).map fun (v, next) => (v, next, s.2)
  hostSet := fun owner key value s =>
    if owns keys owner key then some (.ret .undef, s.1, store s.2 key (.prim value))
    else (base.hostSet owner key value s.1).map fun (v, next) => (v, next, s.2)
  hostSetHandle := fun owner key handle callable s =>
    if owns keys owner key then some (.ret .undef, s.1, store s.2 key (.handle handle callable))
    else (base.hostSetHandle owner key handle callable s.1).map fun (v, next) => (v, next, s.2)
  hostInObject := fun owner => owner == "globalThis" || base.hostInObject owner
  hostIn := fun owner key s =>
    if owns keys owner key then some ((s.2.lookup key).isSome, s)
    else (base.hostIn owner key s.1).map fun (v, next) => (v, next, s.2)

theorem initial_absence (base : World) (keys : List String) (key : String)
    (valid : eligible key = true) (mem : key ∈ keys) :
    let w := world base keys
    w.observeRef (.property "globalThis" key) w.init = some (.inr (.prim .undef), w.init) ∧
    w.hostIn "globalThis" key w.init = some (false, w.init) := by
  have ne : key ≠ "globalThis" := by
    intro eq
    simp [eligible, eq] at valid
  simp [World.observeRef, world, owns, ne, valid, mem]

/-- Assignment creates an own property and subsequent Get returns the
actual handed handle, including after an earlier write to the same slot. -/
theorem handle_readback (base : World) (keys : List String) (key : String)
    (valid : eligible key = true) (mem : key ∈ keys)
    (s : (world base keys).σ) (handle : Nat) (callable : Bool) :
    let w := world base keys
    ∃ next, w.hostSetHandle "globalThis" key handle callable s = some (.ret .undef, next) ∧
      w.observeRef (.property "globalThis" key) next = some (.inr (.handle handle), next) ∧
      w.hostIn "globalThis" key next = some (true, next) ∧
      w.hostRef (.binding key) next = none ∧
      w.globalTypeof key next = some (.ret (.str (if callable then "function" else "object")), next) := by
  have ne : key ≠ "globalThis" := by
    intro eq
    simp [eligible, eq] at valid
  simp [World.observeRef, world, owns, ne, valid, mem, store, Slot.value, Slot.tag, binding] <;> cases callable <;> rfl

end EsmSplit.Approaches.Operations.FreshGlobal

end

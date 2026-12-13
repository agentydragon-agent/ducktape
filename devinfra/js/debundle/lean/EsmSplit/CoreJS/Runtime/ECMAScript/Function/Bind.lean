module

public import EsmSplit.CoreJS.Runtime

public section

/-! A callable program object with just length and name (including concise methods
and arrows) needs no own prototype to bind. The keys request excludes proxies;
neither keys nor metadata decide constructibility. The result is opaque except for
name, length, identity and forwarding calls or direct construction. -/

open CoreJS

namespace CoreJS.BoundFunctions

structure Call where
  target : WVal
  thisArg : WVal
  prefixArgs : List WVal

structure Entry extends Call where
  name : JSString
  length : Nat

structure State where
  entries : Array Entry := #[]

inductive Pending where
  | targetType (call : Call)
  | targetKeys (call : Call)
  | targetLength (call : Call)
  | targetName (call : Call) (length : Nat)

abbrev Next := Request × Option Pending × State

private def identityPrefix := "CoreJS.boundFunction."

private def identity (index : Nat) : String := identityPrefix ++ toString index

private def index? (name : String) : Option Nat := do
  let index ← (← name.dropPrefix? identityPrefix).toString.toNat?
  guard (name == identity index)
  return index

/-- The evaluator's state-independent classifiers recognize this private
namespace. Call and property observations also check the allocated index. -/
def isIdentity (name : String) : Bool := (index? name).isSome

def find? (state : State) (name : String) : Option Entry :=
  index? name >>= fun index => state.entries[index]?

/-- The allocated identities that a world may retain. -/
def identities (state : State) : List String :=
  (List.range state.entries.size).map identity

def read (state : State) (owner key : String) : Option WVal := do
  let bound ← find? state owner
  match key with
  | "name" => return .prim (.str bound.name)
  | "length" => return .prim (.num (Float.ofNat bound.length))
  | _ => none

def call? (state : State) (name : String) (args : List WVal) : Option Request := do
  let bound ← find? state name
  return .call bound.target bound.thisArg (bound.prefixArgs ++ args)

/-- Direct `new bound(...)` substitutes the target for newTarget, ignores bound
this and lets the evaluator check the target's actual constructor capability.
A different newTarget or an opaque native target needs separate evidence. -/
def construct? (state : State) (name : String) (newTarget : WVal) (args : List WVal) : Option Request := do
  let .host actual := newTarget | none
  guard (actual == name)
  let bound ← find? state name
  let .handle _ := bound.target | none
  return .construct bound.target (bound.prefixArgs ++ args)

private def notCallable (state : State) : Next :=
  (.throw (.error .type "Function.prototype.bind target is not callable"), none, state)

def start (state : State) (target : WVal) (args : List WVal) : Next :=
  let call : Call := ⟨target, args.headD (.prim .undef), args.drop 1⟩
  match target with
  | .handle _ =>
    (.prim .valueTypeof [target], some (.targetType call), state)
  | .host Object.setPrototypeOfHandle =>
    (.get target (.prim (.str "length")), some (.targetLength call), state)
  | .prim _ | .wellKnownSymbol _ | .error .. => notCallable state
  | _ => (.unknown "Function.prototype.bind requires a modeled function", none, state)

private def boundLength (value : WVal) (prefixLength : Nat) : Option Nat := do
  let .prim (.num n) := value | none
  if n.isInf then none else
  let limit := Float.ofNat 9007199254740991
  if n < -limit || n > limit then none else
  some (max (0 : Int) (Num.truncInt n - Int.ofNat prefixLength)).toNat

private def boundName : WVal → JSString
  | .prim (.str name) => JSString.text "bound " ++ name
  | _ => JSString.text "bound "

def resume (state : State) (pending : Pending) (reply : Told) : Next :=
  match pending, reply with
  | _, .threw value => (.throw value, none, state)
  | .targetType call, .value (.prim (.str "function")) =>
    (.keys call.target, some (.targetKeys call), state)
  | .targetType _, .value _ =>
    notCallable state
  | .targetKeys call, .keys keys =>
    if keys == ["length", "name"] || ["prototype", "name", "length"].all keys.contains then
      (.get call.target (.prim (.str "length")), some (.targetLength call), state)
    else (.unknown "Function.prototype.bind unsupported own keys",
      none, state)
  | .targetLength call, .value value =>
    match boundLength value call.prefixArgs.length with
    | some length => (.get call.target (.prim (.str "name")), some (.targetName call length), state)
    | none => (.unknown "Function.prototype.bind target has unsupported length metadata", none, state)
  | .targetName call length, .value name =>
    let entry : Entry := {toCall := call, name := boundName name, length}
    (.done (.host (identity state.entries.size)), none, {entries := state.entries.push entry})
  | _, _ => (.unknown "unexpected Function.prototype.bind observation", none, state)

/-- Both dispatch paths require the allocated entry. Only an ordinary call can
use the stored receiver; direct construction preserves prefix order. -/
theorem forward_entry (s : State) (name : String) (entry : Entry) (args : List WVal)
    (found : find? s name = some entry) (target : entry.target = .handle k) :
    call? s name args = some (.call (.handle k) entry.thisArg (entry.prefixArgs ++ args)) ∧
    construct? s name (.host name) args = some (.construct (.handle k) (entry.prefixArgs ++ args)) := by
  simp [call?, construct?, found, target, guard]

theorem reject_unallocated (s : State) (name : String) (args : List WVal)
    (missing : find? s name = none) :
    call? s name args = none ∧ construct? s name (.host name) args = none := by
  simp [call?, construct?, missing, guard]

/-- There is no prototype read and no allocation before the two ordered Gets.
An abrupt completion cannot install a partial binding. -/
theorem method_metadata (s : State) (c : Call) (pending : Pending) (err : WVal) :
    resume s (.targetKeys c) (.keys ["length", "name"]) =
      (.get c.target (.prim (.str "length")), some (.targetLength c), s) ∧
    resume s pending (.threw err) = (.throw err, none, s) := by
  exact ⟨rfl, by cases pending <;> rfl⟩

end CoreJS.BoundFunctions

end

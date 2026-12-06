import EsmSplit.CoreJS.Value

/-! Partial host semantics for the intrinsic Error function. A string argument needs
no coercion and creates a fresh error with an own message property. Stack traces,
options and subclass construction require further observations from the host. -/

namespace CoreJS.HostErrors

private def instancePrefix := "Error instance "

private def index? (name : String) : Option Nat := do
  let digits ← name.dropPrefix? instancePrefix
  let index ← digits.toString.toNat?
  guard (toString index == digits.toString)
  return index

def identity? (name : String) : Option HostObjectIdentity := do
  let _ ← index? name
  return { identity := name }

def call (messages : Array JSString) (message : JSString) : Request × Array JSString :=
  (.done (.host s!"{instancePrefix}{messages.size}"), messages.push message)

def read (messages : Array JSString) (owner key : String) : Option WVal := do
  guard (key == "message")
  return .prim (.str (← messages[(← index? owner)]?))

end CoreJS.HostErrors

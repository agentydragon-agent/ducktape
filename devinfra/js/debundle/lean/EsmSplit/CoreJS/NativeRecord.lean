module

public import EsmSplit.CoreJS.Syntax

@[expose] public section

namespace CoreJS.NativeRecord

def slot : Name :=
  ":import.meta"

def resolver (id : Nat) :=
  Func.opaque (.fixed "resolve") .method false 1 id 0 [] .world

/-- The resolver is a fresh nonconstructor. Its code identity is private to
the entry record, with no JS binding capabilities. A call runs the common
opaque world with the actual receiver and arguments. -/
def initial (url : String) (id : Nat) : Expr :=
  .obj [.proto .null, .init (.str "url") (.str url), .init (.str "resolve") (.func (resolver id))]

end CoreJS.NativeRecord

end

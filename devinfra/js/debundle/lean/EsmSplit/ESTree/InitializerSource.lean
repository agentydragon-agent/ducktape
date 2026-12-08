import EsmSplit.ESTree.OutputCheck
import EsmSplit.ESTreeEmit
import NativeJs.Lexer

/-! Source realization for a same-site initializer call. The linker must separately
check the provider, captures, schedule, and destination cell before publication. -/

namespace ESTree.InitializerSource

open ESTree

private def readDeclaration (unit : TopLevel) : Except String (VariableKind × Identifier × VariableDeclarator × Expr) := do
  let .statement (.declaration (.variable d)) := unit.item | throw "expected a variable declaration"
  let #[v] := d.declarations | throw "expected one declarator"
  let .identifier id := v.id | throw "expected a binding identifier"
  let some rhs := v.init | throw "expected an initializer"
  unless [.var, .let_, .const].contains d.kind do throw "unsupported variable declaration"
  return (d.kind, id, v, rhs)

private def projection (rhs : Expr) (source : String) : Program :=
  { sourceType := .module, sourceText := some source
    body := #[{ span := none, item := .statement (.expression rhs none) }] }

/-- Authenticate both reread units against the declaration being factored. Dropping
the synthetic arrow for the RHS comparison preserves the existing independent
checks for nested binders and observable source text of original callables.
Import resolution and execution order belong to the linked program check. -/
def check (source : String) (original caller provider : TopLevel) (providerText helper : String) :
    Except String Unit := do
  let (kind, name, _, rhs) ← readDeclaration original
  unless rhs matches .call .. do throw "expected a call initializer"
  let (outKind, outName, _, .call (.identifier callee) #[] false) ← readDeclaration caller |
    throw "expected a direct zero-argument initializer call"
  unless kind == outKind && name.name == outName.name && callee.name == helper && callee.binding == some .imported do
    throw "initializer destination or imported callee differs"
  let (.const, binding, _, .arrow fn) ← readDeclaration provider | throw "expected a const arrow provider"
  unless binding.name == helper && !fn.async && !fn.generator && fn.params.isEmpty do
    throw "initializer provider differs"
  let .expression body := fn.body | throw "expected an expression-bodied initializer provider"
  OutputCheck.compare (← OutputCheck.original source []) (projection rhs source) (projection body providerText)

/-- Render the two declarations from a resolved source unit. Taking the original
RHS after the lexed assignment token keeps parentheses, comments, and callable
text even for one declarator of a comma-separated declaration. The module
planner supplies a fresh helper name and owns the import and export lists. -/
def render (source : OutputCheck.Original) (original : TopLevel) (helper : String) : Except String (String × String) := do
  unless EsmSplit.ESTreeEmit.printableBinding helper do throw "invalid initializer helper name"
  let (kind, name, v, rhs) ← readDeclaration original
  if helper == name.name then throw "initializer helper shadows its destination"
  unless rhs matches .call .. do throw "expected a call initializer"
  let some span := v.span | throw "missing declarator source range"
  let text ← source.renderSlice span (.declarator v)
  let (binding, rest) ← NativeJs.scan (.start text) false
  let (equals, _) ← NativeJs.scan rest false
  unless binding.kind == .word name.name && equals.kind == .punct "=" do throw "declarator source differs"
  let value := (String.Pos.Raw.mk equals.byteStop).extract text text.rawEndPos
  return (s!"{kind.toString} {name.name} = {helper}();", s!"const {helper} = () => ({value});")

/-- Render an experimental owner-cell form for a standalone var call
initializer. The owner declares the exported live cell, and the old site calls
a writer whose right-hand side is the original expression. This is source
realization only; the linked checker must prove the changed cell ownership. -/
def renderOwned (source : OutputCheck.Original) (original : TopLevel) (helper : String) :
    Except String (String × String × String) := do
  unless EsmSplit.ESTreeEmit.printableBinding helper do throw "invalid initializer helper name"
  let (kind, name, v, rhs) ← readDeclaration original
  unless kind == .var do throw "owner-cell prototype requires a var declaration"
  if helper == name.name then throw "initializer helper shadows its destination"
  unless rhs matches .call .. do throw "expected a call initializer"
  let some span := v.span | throw "missing declarator source range"
  let text ← source.renderSlice span (.declarator v)
  let (binding, rest) ← NativeJs.scan (.start text) false
  let (equals, _) ← NativeJs.scan rest false
  unless binding.kind == .word name.name && equals.kind == .punct "=" do
    throw "declarator source differs"
  let value := (String.Pos.Raw.mk equals.byteStop).extract text text.rawEndPos
  let owner := "export var " ++ name.name ++ ";\nexport function " ++ helper ++ "() {\n  return " ++
    name.name ++ " = (\n" ++ value ++ "\n  );\n}"
  return (name.name, s!"{helper}();", owner)

/-- Check the moved cell declaration, same-site writer call, and exact original
right-hand side in the owner's assignment. The caller imports the owner's live
cell separately so every remaining read resolves to that cell. -/
def checkOwned (source : String) (original caller ownerBinding ownerWriter : TopLevel)
    (ownerText helper : String) : Except String Unit := do
  let (.var, name, _, rhs) ← readDeclaration original |
    throw "owner-cell prototype requires a var declaration"
  unless rhs matches .call .. do throw "expected a call initializer"
  let .statement (.expression (.call (.identifier callee) #[] false) _) := caller.item |
    throw "expected a direct zero-argument owner initializer call"
  unless callee.name == helper && callee.binding == some .imported do
    throw "initializer call does not use the imported owner writer"
  let .exportNamed { declaration := some (.variable { kind := .var, declarations := #[{
      id := .identifier ownerName, init := none, .. }], .. }), source := none, specifiers := #[], .. } := ownerBinding.item |
    throw "expected an exported uninitialized owner var"
  unless ownerName.name == name.name && ownerName.declares do
    throw "owner cell differs from the original binding"
  let .exportNamed { declaration := some (.function_ fn), source := none, specifiers := #[], .. } := ownerWriter.item |
    throw "expected an exported owner writer function"
  unless fn.id.map (·.name) == some helper && !fn.async && !fn.generator && fn.params.isEmpty do
    throw "owner writer function differs"
  let .block #[.return_ (some (.assign .assign (.identifier assigned) body))] := fn.body |
    throw "expected the owner writer to return one binding assignment"
  unless assigned.name == name.name && assigned.binding == some .module do
    throw "owner writer assigns a different binding"
  OutputCheck.compare (← OutputCheck.original source []) (projection rhs source) (projection body ownerText)

end ESTree.InitializerSource

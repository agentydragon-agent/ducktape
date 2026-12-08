import EsmSplit.ESTree.InitializerSource
import EsmSplit.ESTree.OutputCheck
import EsmSplit.ESTreeSource
import NativeJs.Input

namespace ESTree.InitializerSource

private def importsProvider (request : String) : TopLevel → Bool
  | { item := .import_ import_, .. } => import_.source.value == some (.string request)
  | _ => false

private def namedImports (declaration : ImportDeclaration) : Except String (Array (String × String)) :=
  declaration.specifiers.mapM fun
    | .named (.identifier imported) localName => pure (imported.name, localName.name)
    | _ => throw "expected named identifier imports from the provider module"

private def staticRequests (program : Program) : Array LiteralValue :=
  program.body.filterMap fun unit =>
    match unit.item with
    | .import_ declaration => declaration.source.value
    | .exportNamed declaration => declaration.source.bind (·.value)
    | .exportAll declaration => declaration.source.value
    | _ => none

private def slice (source : OutputCheck.Original) (start stop : Nat) : Except String String :=
  if start == stop then pure "" else source.renderSlice ⟨start, stop⟩ (.stmt .empty)

private def declarationExportNames : Declaration → Array String
  | .variable declaration => declaration.declarations.filterMap fun row =>
      match row.id with
      | .identifier id => some id.name
      | _ => none
  | .function_ function =>
      match function.id with
      | some id => #[id.name]
      | none => #[]
  | .class_ class_ =>
      match class_.id with
      | some id => #[id.name]
      | none => #[]

private def exportedName : ModuleExportName → Except String String
  | .identifier id => pure id.name
  | .string literal => do
      let some name := literal.string? | throw "expected a string export name"
      pure name

private def moduleExportNames (program : Program) : Except String (Array String) := do
  program.body.foldlM (init := #[]) fun names top => do
    match top.item with
    | .exportNamed declaration =>
      let names := names ++ (declaration.declaration.map declarationExportNames).getD #[]
      declaration.specifiers.foldlM (init := names) fun names spec =>
        return names.push (← exportedName spec.exported)
    | .exportDefault _ => pure (names.push "default")
    | .exportAll _ => pure (names.push "*")
    | _ => pure names

/-- Render the selected, standalone stock declaration and extend an existing named
import of its provider. Only the caller declaration and import clause are replaced.
The linked checker authenticates the destination and captures in the resulting files. -/
def renderModules (callerTextBefore providerTextBefore request helper : String) (stockCaller : NativeJs.ResolvedProgram)
    (siteIndex : Nat) : Except String (String × String) := do
  if callerTextBefore.contains helper || providerTextBefore.contains helper then
    throw "initializer helper name already occurs in a changed module"
  let body := stockCaller.program.body
  let some original := body[siteIndex]? | throw "missing initializer declaration"
  let indices := Array.range body.size
  let #[importIndex] := indices.filter (fun i => importsProvider request body[i]!) |
    throw "expected one existing import of the initializer provider"
  let { item := .import_ import_, span := some importSpan } := body[importIndex]! |
    throw "missing provider import source range"
  let some siteSpan := original.span | throw "missing initializer source range"
  let _ ← namedImports import_
  unless importSpan.stop ≤ siteSpan.start do throw "expected provider import before initializer"
  let source ← OutputCheck.original callerTextBefore []
  let (callerText, providerText) ← InitializerSource.render source original helper
  let [importLead, importRest] := (← slice source importSpan.start importSpan.stop).splitOn "{" |
    throw "expected a named imports clause"
  let callerModule :=
    (← slice source 0 importSpan.start) ++ importLead ++ "{" ++ helper ++ ", " ++ importRest ++
    (← slice source importSpan.stop siteSpan.start) ++ callerText ++
    (← slice source siteSpan.stop (ESTreeSource.ranges callerTextBefore).utf16Length)
  let providerModule := providerTextBefore ++ "\n" ++ providerText ++ "\nexport { " ++ helper ++ " };\n"

  return (callerModule, providerModule)

/-- Render an experimental owner-cell prototype. The original var binding
moves into the provider. Its exported writer is called where the original
initializer ran, while callers import the provider's live cell for every read. -/
def renderOwnedModules (callerTextBefore providerTextBefore request helper : String)
    (stockCaller stockProvider : NativeJs.ResolvedProgram) (siteIndex : Nat) :
    Except String (String × String) := do
  if callerTextBefore.contains helper || providerTextBefore.contains helper then
    throw "initializer helper name already occurs in a changed module"
  let body := stockCaller.program.body
  let some original := body[siteIndex]? | throw "missing initializer declaration"
  let .statement (.declaration (.variable { kind := .var, declarations := #[{
      id := .identifier binding, init := some (.call ..), .. }], .. })) := original.item |
    throw "owner-cell prototype requires a standalone var call initializer"
  let indices := Array.range body.size
  let #[importIndex] := indices.filter (fun i => importsProvider request body[i]!) |
    throw "expected one existing import of the initializer provider"
  let { item := .import_ import_, span := some importSpan } := body[importIndex]! |
    throw "missing provider import source range"
  let some siteSpan := original.span | throw "missing initializer source range"
  let imports ← namedImports import_
  unless !(imports.any fun (_, localName) => localName == binding.name || localName == helper) do
    throw "owner binding or helper already occurs in the provider import"
  unless importSpan.stop ≤ siteSpan.start do throw "expected provider import before initializer"
  let existingOwnerExports ← moduleExportNames stockProvider.program
  unless !(existingOwnerExports.contains binding.name || existingOwnerExports.contains helper) do
    throw "owner binding or helper is already exported by the provider"
  let source ← OutputCheck.original callerTextBefore []
  let (ownerName, callerText, providerText) ← InitializerSource.renderOwned source original helper
  unless ownerName == binding.name do throw "owner binding differs from the selected declaration"
  let [importLead, importRest] := (← slice source importSpan.start importSpan.stop).splitOn "{" |
    throw "expected a named imports clause"
  let callerModule :=
    (← slice source 0 importSpan.start) ++ importLead ++ "{" ++ helper ++ ", " ++ ownerName ++ ", " ++ importRest ++
    (← slice source importSpan.stop siteSpan.start) ++ callerText ++
    (← slice source siteSpan.stop (ESTreeSource.ranges callerTextBefore).utf16Length)
  let providerModule := providerTextBefore ++ "\n" ++ providerText ++ "\n"
  return (callerModule, providerModule)

/-- Compare the actual reread modules with the selected stock declaration and import.
Preserve all static requests and authenticate the added public name and both bodies. -/
def checkModules (callerTextBefore providerModule request helper : String) (siteIndex : Nat)
    (stockCaller stockProvider caller provider : NativeJs.ResolvedProgram) : Except String Unit := do
  let body := stockCaller.program.body
  let #[importIndex] := (Array.range body.size).filter (fun i => importsProvider request body[i]!) |
    throw "expected one existing provider import"
  let .import_ import_ := body[importIndex]!.item | throw "missing provider import"
  let imports ← namedImports import_
  let some original := body[siteIndex]? | throw "missing initializer declaration"
  unless staticRequests caller.program == staticRequests stockCaller.program &&
      staticRequests provider.program == staticRequests stockProvider.program do
    throw "static requests changed"
  unless caller.writtenImports == stockCaller.writtenImports && provider.writtenImports == stockProvider.writtenImports do
    throw "writes to imported bindings changed"
  unless caller.program.body.size == body.size && provider.program.body.size == stockProvider.program.body.size + 2 do
    throw "unexpected top-level units"
  let .import_ checkedImport := caller.program.body[importIndex]!.item |
    throw "the provider import moved"
  unless checkedImport.source.value == import_.source.value &&
      (← namedImports checkedImport) == #[(helper, helper)] ++ imports do
    throw "the provider import did not preserve its original bindings"
  let .exportNamed { declaration := none, specifiers := #[
      { local_ := .identifier localName, exported := .identifier exported }], source := none, .. } :=
      provider.program.body[stockProvider.program.body.size + 1]!.item |
    throw "expected one added provider export"
  unless localName.name == helper && exported.name == helper do throw "the added provider export differs"
  InitializerSource.check callerTextBefore original caller.program.body[siteIndex]!
    provider.program.body[stockProvider.program.body.size]! providerModule helper

/-- Reread and authenticate the experimental owner-cell source form. This
checks the emitted syntax and module namespaces; behavioral certification is
separate and remains experimental. -/
def checkOwnedModules (callerTextBefore request helper : String) (siteIndex : Nat)
    (stockCaller stockProvider caller provider : NativeJs.ResolvedProgram) : Except String Unit := do
  let body := stockCaller.program.body
  let #[importIndex] := (Array.range body.size).filter (fun i => importsProvider request body[i]!) |
    throw "expected one existing provider import"
  let .import_ import_ := body[importIndex]!.item | throw "missing provider import"
  let imports ← namedImports import_
  let some original := body[siteIndex]? | throw "missing initializer declaration"
  unless staticRequests caller.program == staticRequests stockCaller.program &&
      staticRequests provider.program == staticRequests stockProvider.program do
    throw "static requests changed"
  unless caller.writtenImports == stockCaller.writtenImports &&
      provider.writtenImports == stockProvider.writtenImports do
    throw "writes to imported bindings changed"
  unless caller.program.body.size == body.size &&
      provider.program.body.size == stockProvider.program.body.size + 2 do
    throw "unexpected top-level units"
  let .import_ checkedImport := caller.program.body[importIndex]!.item |
    throw "the provider import moved"
  let .statement (.declaration (.variable { declarations := #[{
      id := .identifier binding, .. }], .. })) := original.item |
    throw "owner-cell prototype requires a standalone variable declaration"
  unless checkedImport.source.value == import_.source.value &&
      (← namedImports checkedImport) == #[(helper, helper), (binding.name, binding.name)] ++ imports do
    throw "the provider import did not add the owner writer and live cell"
  unless (← moduleExportNames caller.program) == (← moduleExportNames stockCaller.program) do
    throw "the caller's public module exports changed"
  unless (← moduleExportNames provider.program) ==
      (← moduleExportNames stockProvider.program) ++ #[binding.name, helper] do
    throw "the owner module exports differ from its original exports plus the private owner API"
  InitializerSource.checkOwned callerTextBefore original caller.program.body[siteIndex]!
    provider.program.body[stockProvider.program.body.size]!
    provider.program.body[stockProvider.program.body.size + 1]! (provider.program.sourceText.getD "") helper

end ESTree.InitializerSource

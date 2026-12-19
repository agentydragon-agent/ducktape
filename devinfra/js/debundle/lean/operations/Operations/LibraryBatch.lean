module

public import Operations.Discover
public import Operations.Resolved
public import Operations.SelectorResolution
public import Operations.SelectorSpecTree
import Hash.Sha256.Fast
import Hash.Sha256.Hex

public section
namespace EsmSplit.Approaches.Operations.LibraryBatch

/-- The ordinary resolved operation, before request retention, source-order proposals,
renames, startup or publication. Only the complete, single main bundle is supported. -/
structure Input where
  initial : GraphState
  existing : List String
  steps : List Resolved.Step
  chunk : Resolved.ChunkPlacement
  files : GraphInput

def load (entry spec : System.FilePath) (identifierSpans : Bool) (promises : List CoreJS.HostPromise) :
    IO Input := do
  let some name := entry.fileName | throw (IO.userError "expected entry filename")
  let tree ← AuthoredSpec.loadTree (spec / "config.yaml") (spec / "modules")
  let chunk := tree.config.mainChunkId
  unless tree.modules.all (·.chunk == chunk) && tree.config.moduleRoots.all (·.2 == chunk) &&
      tree.config.chunkImports.all (·.1 == chunk) && tree.config.unassignedMode.all (·.1 == chunk) &&
      tree.config.importOrder.all (·.1 == chunk) do
    throw (IO.userError "expected a single authored chunk")
  let mode := (tree.config.unassignedMode.toList.lookup chunk).getD .inlineInEntry
  unless mode == .inlineInEntry || (mode matches .catchallFile _) do throw (IO.userError "unsupported residual mode")
  let priority := (tree.config.importOrder.toList.lookup chunk).getD #[]
  for owner in priority do
    unless tree.modules.any (·.canonicalPath == owner) || mode.catchall == some owner do
      throw (IO.userError s!"{chunk}::{owner}: import_order names a missing selector module")
  let parsed ← ModuleFiles.loadModule entry (identifierSpans := identifierSpans)
  let source ← IO.ofExcept (GraphModule.fromAST name parsed.program parsed.writtenImports parsed.constructorOffsets)
  unless (← IO.ofExcept source.dependencies).isEmpty do throw (IO.userError "expected a complete entry bundle")
  let root := entry.parent.getD "."
  let files ← discover source [] root false [name] (CoreJS.HostPromise.importMetaAbsentKeys promises)
  let files := { files with repeatSelections := true }
  let modules := tree.modules.map fun m =>
    ({ path := m.path, canonicalPath := some m.canonicalPath, spec := m.contents } : SelectorCandidates.ModuleSpec)
  let digest := Hash.Sha256.Hex.encode (Hash.Sha256.Fast.sha256 source.source.toUTF8)
  let input : SelectorCandidates.ChunkProgram := {
    program := source.ast, chunk, modules, mode, sourceSha256 := some digest
    importOrder := priority
    chunkImports := tree.config.chunkImports.toList.lookup chunk }
  let (mods, placement, matched) ← IO.ofExcept ((SelectorResolution.resolveWithHelpers files name input).mapError (·.reason))
  let checked ← IO.ofExcept (SelectorResolution.certify files mods { chunk, file := name, placement } matched)
  let steps ← IO.ofExcept (Resolved.steps files [checked.chunk] [⟨chunk, name⟩] [])
  if steps.isEmpty then throw (IO.userError "no resolved batch")
  let existing ← ((steps.flatMap (·.moves)).map (·.operation.target)).filterM fun (target : String) => (root / target).pathExists
  return ⟨← IO.ofExcept (GraphState.init promises name files), existing, steps, checked.chunk, files⟩

end EsmSplit.Approaches.Operations.LibraryBatch
end

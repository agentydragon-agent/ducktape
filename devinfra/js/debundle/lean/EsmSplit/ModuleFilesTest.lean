import EsmSplit.ModuleFiles
import NativeJs.Input

open Lean EsmSplit ModuleFiles

private def containsText (text needle : String) : Bool :=
  (text.splitOn needle).length > 1

private def outputPart (work : System.FilePath) (names : List String) : IO OutputPart := do
  let source := "export const value = 1;"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let programs := names.foldl (fun programs name => programs.insert name parsed.program) ({} : ESTree.Files)
  return { programs, source, input := work / "input.mjs", work }

private def verifyError (part : OutputPart) (out : System.FilePath) : IO String := do
  let result ←
    (certifyOutput (α := Unit) [part] out part.work true false
      (preferNative := true) fun _ => pure (.ok ())).toBaseIO
  match result with
  | .error error => return toString error
  | .ok (.error refusal) => return refusal.reason
  | .ok (.ok _) => throw (IO.userError "expected native output verification to fail")

private def checkFirstConcurrentFailure (work : System.FilePath) : IO Unit := do
  let part ← outputPart work ["a.mjs", "b.mjs"]
  let out := work / "multiple-failures"
  IO.FS.createDir out
  IO.FS.writeFile (out / "a.mjs") "const ="
  IO.FS.writeFile (out / "b.mjs") "let ="
  let error ← verifyError part out
  unless containsText error "a.mjs" do
    throw (IO.userError s!"first module failure was not reported: {error}")
  if containsText error "b.mjs" then
    throw (IO.userError s!"later module failure replaced the first: {error}")

private def checkModuleSet (work : System.FilePath) : IO Unit := do
  let part ← outputPart work ["entry.mjs"]
  let out := work / "module-set"
  IO.FS.createDir out
  IO.FS.writeFile (out / "entry.mjs") "export const value = 1;"
  IO.FS.writeFile (out / "unexpected.mjs") "export {};"
  let error ← verifyError part out
  unless containsText error "output module set differs" do
    throw (IO.userError s!"module-set mismatch was not reported: {error}")

def main : IO Unit := do
  IO.FS.withTempDir fun work => do
    checkFirstConcurrentFailure work
    checkModuleSet work

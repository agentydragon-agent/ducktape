module

public import Operations.SelectorResolution

public section

namespace EsmSplit.Approaches.Operations.NamedSlices

/-- A proposal in one input file. Paths are full graph module names;
ordinals are file-local split-node indices in execution order. -/
structure Slice where
  chunk : String
  source : String
  logicalOwner : String
  target : String
  units : List Nat
  deriving Repr, BEq

/-- Test-only entry point. Resolve the original spec so an inferred private
helper cannot be confused with an authored pin for the same function. -/
def propose (files : GraphInput) (file : String) (spec : SelectorCandidates.ChunkProgram)
    (owner : String) : Except String (List Slice) := do
  let (expanded, placement, receipt) ←
    (SelectorResolution.resolveWithHelpers files file spec).mapError (·.reason)
  let checked ← SelectorResolution.certify files expanded
    { chunk := spec.chunk, file, placement, intervalCatchall := receipt.mode.intervalCatchall } receipt
  let some original := spec.modules.find? (fun m => m.canonicalPath.getD m.path == owner)
    | throw s!"unknown logical owner {owner}"
  let some resolved := expanded.find? (fun m => m.canonicalPath.getD m.path == owner)
    | throw s!"missing resolved owner {owner}"
  let some (_, source, _) := files.files.find? (·.1.name == file) | throw s!"unknown source {file}"
  -- resolveWithHelpers normalizes export pins in place, then appends only
  -- its discovered helper members. Protect structural hits and exports too.
  let publicNames := Std.HashSet.ofList (source.exports.map Prod.snd)
  let hits := Std.HashSet.ofList (receipt.hits.map (·.ordinal))
  let mut helpers : Std.HashSet Nat := {}
  for member in resolved.spec.members.toList.drop original.spec.members.size do
    let name := member.binding.name
    if let [i] := checked.index.getD name [] then
      unless publicNames.contains name || hits.contains i do helpers := helpers.insert i
  let mut runs : Array (Array Nat) := #[]
  let mut inside := false
  for i in SelectorResolution.executable files file do
    let some (j, who) := SelectorResolution.row checked.chunk i | throw s!"missing row {i}"
    unless j == i do throw s!"stale row {i}"
    if who == some owner then
      if inside then runs := runs.modify (runs.size - 1) (·.push i)
      else runs := runs.push #[i]
      inside := true
    else inside := false
  let [anchor] := runs.toList.filter (·.any (!helpers.contains ·))
    | throw s!"{owner}: protected units must occupy one canonical run"
  let reserved := (expanded.map (fun m => m.canonicalPath.getD m.path)).toList ++
    receipt.mode.catchall.toList ++ (receipt.mode.intervalCatchall.toList.flatMap fun name =>
      (SelectorReadback.residualRuns name checked.remaining).toList.map Prod.fst)
  runs.toList.mapM fun run => do
    let path := if run == anchor then owner else s!"{owner}-part-{run[0]!}"
    if path != owner && reserved.contains path then throw s!"reserved slice path {path}"
    return ⟨spec.chunk, file, owner, Resolved.moduleTarget file spec.chunk path, run.toList⟩

end EsmSplit.Approaches.Operations.NamedSlices

end

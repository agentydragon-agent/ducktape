module

import Operations.CallableCache
import Operations.CallablePromotion
import Operations.InputSlices
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles
open EsmSplit.Approaches.Operations.CallablePromotion

private def limits : IO Unit := do
  let rows (n : Nat) : Entries := (List.range n).map fun i => ((i, 1), "x")
  let allowed := fun w xs => (CallableCache.preflight w xs).isOk
  let w : CallableCache.Work := ⟨256, 1048576, 16384⟩
  let full := rows CallableCache.rowLimit
  let text := String.ofList (List.replicate (maxBytes / 4) '🌱')
  unless allowed w full && !(allowed w (rows (CallableCache.rowLimit + 1))) &&
      allowed w [((1, 1), text)] && !(allowed w [((1, 1), text), ((1, 2), "x")]) &&
      !(allowed {w with parses := 257} full) && !(allowed {w with units := 16385} full) &&
      !(allowed {w with bytes := 4194305} (rows 1)) && !(allowed {w with bytes := 1048577} full) do
    throw (IO.userError "replay work boundary mismatch")

private def fixture (count : Nat) (tail : String) : Except String CallableReceiver.Plan := do
  let padding := String.ofList (List.replicate 237 'x')
  let factories := (List.range count).map fun i =>
    "function make" ++ toString i ++ "(){return function(){/* 🌱 " ++ padding ++ "*/return 1;};}"
  let source := String.intercalate "\n" (factories ++
    ["function last(){ /*" ++ tail ++ "*/ return 2; }", "export const answer = make0();"])
  CallableReceiver.prepare [("entry.mjs", source)] "entry.mjs"
    [.move ⟨"entry.mjs", "factory.mjs", [0], .exact []⟩]

private def stage (root : System.FilePath) (count : Nat) (edited : Bool) : IO Unit := do
  let p ← IO.ofExcept (fixture count "tail")
  let author ← IO.ofExcept (fixture count (if edited then "edit" else "tail"))
  let start ← IO.monoMsNow
  let some input := InputSlices.derive? p | throw (IO.userError "missing projection")
  let xs := input.entries
  let derived := (← IO.monoMsNow) - start
  unless xs.length == 2 * count + 1 && xs.getLast?.map Prod.fst == some (count, 1) do
    throw (IO.userError "missing nested or final site")
  let parts ← author.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      author.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let out := root / s!"{count}-{edited}"
  let verdict ← certifyOutput parts out (root / "work") fun tree => do
    let _ ← IO.ofExcept (GraphRealization.check p.input p.initial p.final tree)
    let w := CallableCache.work p tree
    unless w.parses == 3 do throw (IO.userError "expected one input and two emitted files")
    let t ← IO.monoMsNow
    let old := check p tree xs
    unless old.isOk == (xs.length ≤ maxEntries && !edited) do
      throw (IO.userError "unexpected conservative result")
    let elapsed := (← IO.monoMsNow) - t
    let t ← IO.monoMsNow
    let result := CallableCache.join p tree input xs
    if edited then
      let .error "physical callable mismatch" := result | throw (IO.userError "stale tail escaped physical checking")
    else
      let ⟨proof⟩ ← IO.ofExcept result
      unless (CallableCache.view p tree xs proof).rows == xs do throw (IO.userError "partial view")
    let cached := (← IO.monoMsNow) - t
    IO.println s!"replay rows={xs.length} bytes={bytes xs} edited={edited} work={repr w} deriveMs={derived} oldOk={old.isOk} oldMs={elapsed} cachedMs={cached}"
    let fewer := xs.dropLast
    for bad in [fewer, fewer ++ [((count, 2), "wrong")], xs ++ xs.take 1, xs.reverse] do
      if (CallableCache.join p tree input bad).isOk then throw (IO.userError "accepted a non-exact projection")
    return result.map fun _ => ()
  unless verdict.isOk == !edited && (← out.pathExists) == !edited do
    throw (IO.userError "wrong publication result")

public def main : IO Unit := IO.FS.withTempDir fun root => do
  limits
  stage root 48 false
  stage root 108 false
  stage root 108 true

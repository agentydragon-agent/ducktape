module

import Operations.SourceExchangeFrame
import Operations.SourceScalarExchange
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS

private def entry := "entry.mjs"
private def source :=
  "const saved = 17; const left = 2; const right = 3; " ++
  "export const answer = saved + left * right; " ++
  "function make() { return function () { return 7; }; } " ++
  "function show(fn) { return fn.toString(); } " ++
  "const value = make(); export const text = show(value); " ++
  "if (text !== 'function () { return 7; }') throw 1;"

private def inspectPair {p : CallableReceiver.Plan} {tree : Readback}
    (view : LiveClosureSource.View p tree) (program : Program) (first second : String) : IO Addr := do
  let .ok linked ready := link program (initialState World.probe program.regions p.final.startupDisplay)
    | throw (IO.userError "could not link exchange")
  let pre :: a :: b :: read :: rest := unitsOf linked
    | throw (IO.userError "missing exchange or dependent read")
  let .decl .const "saved" _ := pre.stmt | throw (IO.userError "missing numeric prefix")
  let .decl .const x _ := a.stmt | throw (IO.userError "missing first declaration")
  let .decl .const y _ := b.stmt | throw (IO.userError "missing second declaration")
  unless x == first && y == second do throw (IO.userError "wrong physical exchange order")
  let some cell := pre.env.vars.lookup "saved" | throw (IO.userError "missing saved cell")
  let execute := LiveClosureSource.units (RecursiveSource.call (W := World.probe) (some view)) 200
  let .ok () before := execute [pre] ready | throw (IO.userError "prefix failed")
  let .ok (.num 17) _ := readCell cell before | throw (IO.userError "prefix did not initialize saved")

  -- This unused module binding rules out Env.Safe for the full scope.
  -- The frame instead checks the free names, then proves execution on the full scope.
  unless [a, b].any (fun u => u.env.vars.lookup "saved" == some cell) do
    throw (IO.userError "expected an unused saved binding in the pair's scope")
  let check := SourceExchangeFrame.check view 200
  let ⟨frame⟩ ← IO.ofExcept (check [a, b] before cell.region)
  for u in [a, b] do
    let .error "protected region runs in the block" := check [a, b] before (u.id + 1)
      | throw (IO.userError "accepted protection of a running unit")
  match ran : execute [a, b] before with
  | .ok () after =>
    have _preserved : after.cellAt cell = before.cellAt cell :=
      SourceExchangeFrame.keeps_cell (a := cell) frame ran
    let .ok (.num 17) _ := readCell cell after | throw (IO.userError "saved value changed")
    let .error "protected region in a statement capture" := check [read] after cell.region
      | throw (IO.userError "ignored the actual read of saved")
    let .ok () _ := execute (read :: rest) after | throw (IO.userError "recursive suffix failed")
    return cell
  | _ => throw (IO.userError "exchanged declarations did not finish")

public def main : IO Unit := do
  let target := "parts/numbers.mjs"
  let p ← IO.ofExcept (CallableReceiver.prepare [(entry, source)] entry
    [.move ⟨entry, target, [0, 2], .exact []⟩])
  let parts ← p.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      p.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  IO.FS.withTempDir fun root => do
    let verdict ← certifyOutput (α := Unit) parts (root / "out") (root / "work") fun tree => do
      let checked ← IO.ofExcept (SourceScalarExchange.check p tree)
      let some moved := checked.candidate.find target | throw (IO.userError "missing split module")
      if moved.body.isEmpty then throw (IO.userError "empty split")
      let original ← inspectPair checked.joined.view p.initial.installed "left" "right"
      let staged ← inspectPair checked.joined.view checked.candidate "right" "left"
      unless original == staged do throw (IO.userError "saved changed address across the split")
      return .ok ()
    IO.ofExcept verdict

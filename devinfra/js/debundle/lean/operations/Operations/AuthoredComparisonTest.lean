module

import Operations.AttemptComparison
import Operations.ScalarAuthoredReceipt
import EsmSplit.CoreJS.SyntaxMatch

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations ModuleFiles ScalarAuthored

/-- Compare the two renderings in memory. Only stageReceipt writes and
parses a directory; it uses these same sources, nodes and display names. -/
private def rendered (s : GraphState) (parts : Array GraphPart) : Except String (List (String × String)) := do
  let rows ← parts.toList.mapM fun part => do
    let programs ← ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      s.nodes part.file.source (some part.file.name) part.renames.display
    let original ← ESTree.OutputCheck.original part.file.source part.renames
    programs.toList.mapM fun (name, program) => do return (name, ← ESTree.Print.program original program)
  return rows.flatten.mergeSort (fun a b => a.1 ≤ b.1)

private def observe (program : Program) (d : Display) (fuel : Nat) : Except String String := do
  let link := (← checkLink program).forWorld ScalarStartup.world d
  let bindings ← EntryExports.resolve program.entry link.linked
  let some cell := bindings.lookup "result" | throw "missing result"
  match Machine.runProgram ScalarStartup.world d fuel program with
  | .fuel => return "fuel"
  | .ok () state =>
    let some (.num n) := (state.cellAt cell).bind (·.value) | throw "missing numeric result"
    return s!"{n}/jobs={state.jobs.size}"
  | _ => throw "unexpected scalar startup"

private def preMotion {f} {h : Handoff f} (p : Inspection h) (retain : Bool) (imports : List (String × List String))
    (order : BatchOrder) (reason : String) : IO Unit := do
  let .error old := p.initial.batchVerdict [] p.moves imports order retain |
    throw (IO.userError "legacy accepted invalid planning input")
  let .error new := p.initial.inspectBatch [] p.moves imports order retain |
    throw (IO.userError "inspection accepted invalid planning input")
  unless old.reason == new.reason && old.reason == reason && old.planned == new.planned do throw (IO.userError s!"{old.reason} / {new.reason}")
  IO.println s!"plan retain={retain} old={old.reason} new={new.reason} tree=none"

private def run (dir out reference : System.FilePath) (fuel : Nat) : IO Unit := do
  let f ← ScalarAuthored.load dir
  let h ← IO.ofExcept (ScalarAuthored.resolve f)
  let p ← IO.ofExcept (inspect h)
  let bytes ← IO.FS.readBinFile reference

  for flag in [false, true] do
    preMotion p flag p.imports .preserve "inference needs one source and no declared import lists"
    preMotion p flag (p.imports ++ [(ScalarTree.entry, [])]) .checked "main.mjs: imports: missing main/pair.mjs (read by units [3])"
  -- The public selector supplies a final graph, but its result does not
  -- identify the winning flag when both attempts install the same program.
  let old ← IO.ofExcept ((p.initial.apply (.batch p.moves p.imports p.order) []).mapError (·.reason))
  let emitted ← IO.ofExcept (rendered old old.parts)
  let obs ← IO.ofExcept (observe old.layout.installed old.startupDisplay fuel)
  unless (← IO.ofExcept (observe p.initial.installed old.startupDisplay fuel)) == obs do
    throw (IO.userError "different source and legacy startup")
  let compare {flag : Bool} {a : BatchAttempt p.initial}
      (seen : p.initial.inspectBatch [] p.moves p.imports p.order flag = .ok a) : IO Unit := do
    let row := AttemptComparison.ofInspection seen
    let .ok legacy := row.legacy | throw (IO.userError "legacy motion refused")
    let scalar ← IO.ofExcept row.scalar
    unless legacy == .allOutcomes && scalar == .allOutcomes do throw (IO.userError "different motion strength")
    let v := PreparedReadback.view p.initial a.parts
    unless (SyntaxMatch.programEq old.layout.installed a.candidate).isSome &&
        (SyntaxMatch.programEq old.checked.program a.program).isSome &&
        old.startupDisplay == v.startupDisplay &&
        (← IO.ofExcept (rendered p.initial a.parts)) == emitted do
      throw (IO.userError "different installation, layout, display or output text")
    unless (← IO.ofExcept (observe a.candidate v.startupDisplay fuel)) == obs do
      throw (IO.userError "different live result or queue at the same fuel")
    IO.println s!"fixed retain={row.retain} old={legacy.label} scalar={scalar.label} startup={obs} fuel={fuel}"
  compare p.inspected
  match kept : p.initial.inspectBatch [] p.moves p.imports p.order true with
  | .error why => throw (IO.userError why.reason)
  | .ok _ => compare kept

  -- One real strict call on the plain attempt. Do not feed either offline
  -- motion verdict into it or turn a retained comparison into a publication.
  let result ← stageReceipt h p bytes fuel (out / "emitted") (out / "work")
  match result with
  | .error why =>
    if ← (out / "emitted").pathExists then throw (IO.userError "refusal promoted output")
    IO.println s!"receipt retain=false refused={why}"
  | .ok ⟨tree, r⟩ =>
    have _same := r.sameCandidate
    have _normal := r.normalResult
    unless (SyntaxMatch.programEq r.run.program old.layout.installed).isSome &&
        tree.files.keys.mergeSort (· ≤ ·) == emitted.map Prod.fst do throw (IO.userError "old installation or file set differs from receipt")
    let some (.num n) := (r.run.source.final.cellAt r.cell).bind (·.value) | throw (IO.userError "missing live cell")
    unless s!"{n}/jobs={r.run.source.final.jobs.size}" == obs do throw (IO.userError "old startup differs from receipt")
    IO.println s!"receipt retain=false result={n}"

public def main (args : List String) : IO Unit := do
  let [dir, out, reference, ticks] := args | throw (IO.userError "expected input, output, reference and fuel")
  let some fuel := ticks.toNat? | throw (IO.userError "invalid fuel")
  run dir out reference fuel

module

import Operations.MachineOuterExportReads
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior CoreJS.LinkedBehavior.JobObservation
open EsmSplit.Approaches.Operations

public def main : IO Unit := do
  let source := "function sum(a, b) { return a + b; } const seed = 40; export const result = sum(seed, 2);"
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  let graph ← IO.ofExcept (GraphState.init [] file.name input)
  let move : MoveOperation := ⟨graph.entry, "math.mjs", [0], .exact []⟩
  let next ← IO.ofExcept ((graph.apply (.batch [move] []) []).mapError (·.reason))
  let .ordered saved := next.layout.proof | throw (IO.userError "missing ordered layout")
  let .isTrue strength := (inferInstance : Decidable (next.layout.strength = .allOutcomes))
    | throw (IO.userError "missing placement strength")
  let .isTrue empty := (inferInstance : Decidable (next.promises = []))
    | throw (IO.userError "unexpected promises")
  have admitted : HostPromise.Worlds next.promises World.probe := by simp [empty, HostPromise.Worlds]
  let (pair, _) ← IO.ofExcept (next.checkSavedStartup admitted strength)
  let cells ← IO.ofExcept (EntryExports.resolve file.name pair.before.linked)
  let some addr := cells.lookup "result" | throw (IO.userError "missing result")
  for value in [MachineOuter.readExport pair.before .completed Machine.call 128 file.name "result" addr,
                MachineOuter.readExport pair.after .completed Machine.call 128 file.name "result" addr] do
    let some (.ok (), .ok (.num 42) _) := value | throw (IO.userError "lost the call result")
  let .error "unsupported changed scope" := MachineOuter.check saved.links pair
    | throw (IO.userError "expected the multi-argument proof gap")

module

import NativeJs.Input
import Operations.LegacyHolds
import Operations.ScalarSchedule
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def entry := "entry.mjs"
private def statePath := "main/state.mjs"
private def writer := "main/writer.mjs"
private def reader := "main/reader.mjs"

-- The source and two request lists of the suspended alias CLI fixture. Lower once and
-- retain the original identities. Construct either target even if legacy motion refuses.
private def init : Except String GraphState := do
  let src ← NativeJs.resolveSource ("const seed = 32; let alias = seed; " ++
    "async function write() { await Promise.resolve(0); alias = 5; } " ++
    "async function read() { const delta = await Promise.resolve(2); return alias + delta; } " ++
    "const writing = write(); export const result = read();")
  let file ← GraphModule.fromAST entry src.program (some src.writtenImports.toList)
  GraphState.init [.ecmascript] entry (← ({} : GraphInput).push file)

private def requests (early : Bool) := [statePath] ++ (if early then [reader,writer] else [writer,reader])

private def batch (early : Bool) : Operation :=
  .batch [⟨entry, statePath, [0,1,2,3], .declared []⟩, ⟨entry, writer, [4], .declared [statePath]⟩,
    ⟨entry, reader, [5], .declared [statePath]⟩] [(entry, requests early)] .checked

private def target (g : GraphState) (early : Bool) : Except String Program := do
  let [m] := g.before.modules | throw "expected one source module"
  let [a,b,c,d,e,f] := m.body | throw "expected six source rows"
  let namedImport := fun path name => CoreJS.Import.mk path [(name,name)]
  let mods : List CoreJS.Module := [
    ⟨entry, (requests early).map fun path => if path == reader then namedImport reader "result" else ⟨path, []⟩,
      [], m.exports⟩,
    ⟨statePath, [], [a,b,c,d], [("write","write"),("read","read")]⟩,
    ⟨writer, [namedImport statePath "write"], [e], []⟩,
    ⟨reader, [namedImport statePath "read"], [f], [("result","result")]⟩]
  LinkedInput.installTemplates ⟨entry, mods⟩ g.templates

private def observation (p : Program) : IO Val := do
  let src ← IO.ofExcept (ScalarStartup.source p [] 256)
  unless src.evaluated.jobs.size == 2 && src.final.jobs.isEmpty do
    throw (IO.userError "expected two queued resumptions followed by a normal drain")
  let publicCells ← IO.ofExcept (EntryExports.resolve p.entry src.linked.linked)
  let some addr := publicCells.lookup "result" | throw (IO.userError "missing result")
  let .ok (.obj promise) _ := readCell addr src.evaluated | throw (IO.userError "missing result promise")
  let some (.fulfilled v) := (src.final.objAt promise).bind Obj.promise | throw (IO.userError "unsettled result")
  return v

-- A before-motion consumer needs just the installed pair; no checked layout or successful
-- graph.apply is an input. The raw rank check is diagnostic until alignment also succeeds.
private def comparePair {p q} (pair : CheckedProbePair p q) (early sameLayout : Bool) : IO Unit := do
  let ids := AlignedScalarRows.source pair
  unless ids == [0,1,2,3,4,5] && AlignedScalarRows.target pair ==
      (if early then [0,1,2,3,5,4] else ids) do throw (IO.userError "wrong actual linked orders")
  let effect := fun i => ScalarSchedule.effect (AlignedScalarRows.row pair i)
  let rank := ScalarSchedule.rank pair
  unless (effect 4).isNone && (effect 5).isNone && ScheduleFrontier.scan effect rank {} (ids.take 5) &&
      ScalarSchedule.valid pair == !early do throw (IO.userError "wrong first frontier conflict")
  let legacy := checkMoveNaming [.ecmascript] pair true
  let scalar := ScalarSchedule.check pair
  let actual := AlignedScalarRows.targetRows pair
  let common := (AlignedScalarRows.target pair).map (AlignedScalarRows.row pair)
  match scalar with
  | .ok ⟨hit⟩ =>
    if early then throw (IO.userError "scalar V admitted the reversed launch")
    let _ := (hit.exactLayout [.ecmascript]).allOutcomes
    let _ := hit.checkpoint ScalarStartup.world [] 256
  | .error why =>
    if sameLayout then
      unless early && why == "conflicting schedule" do throw (IO.userError why)
    else
      unless why == "candidate row mismatch" do throw (IO.userError why)
      match compareUnits actual common with
      | .error diff => IO.println diff.get.reason
      | .ok _ =>
        let blocked := (actual.zip common).filterMap fun (a,b) =>
          if OrderedMachine.compatible [a] [b] then none else some a.id
        unless !blocked.isEmpty || !OrderedMachine.sameStart actual common do
          throw (IO.userError "unexplained candidate row mismatch")
        IO.println s!"candidate alignment: unsupported scope changes {blocked}; same first tick {OrderedMachine.sameStart actual common}"
  match legacy with
  | .ok hit =>
    have _legacyExact := hit.proof.holds
    unless !early && hit.proof.strength == .allOutcomes do throw (IO.userError "unexpected motion acceptance")
  | .error why =>
    unless early do throw (IO.userError why.reason)
    IO.println s!"legacy: {why.reason}"
  unless (← observation q) == .num (if early then 34 else 7) do
    throw (IO.userError "wrong result after FIFO drain")

public def main : IO Unit := do
  let g ← IO.ofExcept init
  unless (← observation g.installed) == .num 7 do throw (IO.userError "wrong source result")
  let safe ← IO.ofExcept (target g false)
  for early in [false,true] do
    let q ← IO.ofExcept (target g early)
    comparePair (← IO.ofExcept (checkProbePair g.installed q)) early false
    -- The split modules have identical scopes in both orders. This second, distinct
    -- baseline isolates the frontier from any failure to align a split with its source.
    comparePair (← IO.ofExcept (checkProbePair safe q)) early true
    match g.apply (batch early) [] with
    | .ok placed =>
      unless !early && (SyntaxMatch.programEq placed.layout.installed q).isSome do
        throw (IO.userError "manually installed candidate differs from accepted authored layout")
    | .error why =>
      unless early && why.scheduleFailure.isSome do throw (IO.userError why.reason)

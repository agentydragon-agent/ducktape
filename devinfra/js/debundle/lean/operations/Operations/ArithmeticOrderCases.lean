module

public import Operations.ArithmeticAudit
public import Operations.Graph
public import Operations.ScalarSchedule

public section

namespace EsmSplit.Approaches.Operations.ArithmeticOrderCases

open CoreJS CoreJS.LinkedBehavior AlignedScalarRows ScheduleFrontier

/-- At one explicit budget, read the entry's live snapshot from the actual linked program. -/
private def beforeValue {p} (link : CheckedLink p World.probe []) : IO String := do
  let api ← IO.ofExcept (EntryExports.resolve p.entry link.linked)
  let some cell := api.lookup "before" | throw (IO.userError "missing before export")
  match Machine.runProgram World.probe [] 128 p with
  | .ok () s =>
    let some (.num n) := (s.cellAt cell).bind (·.value) | throw (IO.userError "missing numeric before")
    return if n == 10 then "10" else if n == 15 then "15" else s!"{n}"
  | .throw _ _ => return "throw"
  | .unknown _ _ => return "unknown"
  | .fuel => return "fuel"
  | .violated why => return s!"violated {why}"

private structure Case where
  name : String
  moved : List Nat
  blocked : Option Nat
  legacyFailure : Option (Nat × Nat) := none
  snapshot : String := "10"

private def cases : List Case := [
  ⟨"cross", [2], some 2, none, "10"⟩,
  ⟨"independent", [0,1,3,4,5], some 3, none, "10"⟩,
  ⟨"together", [0,1,2,3,4,5], none, none, "10"⟩,
  ⟨"snapshot", [1,2], some 1, none, "10"⟩,
  ⟨"early", [1], some 1, some (0,1), "throw"⟩,
  ⟨"advance", [0,1,2,3,5], some 5, some (4,5), "15"⟩,
  ⟨"config", [0,1], none, none, "10"⟩]

/-- Replay prefixes only after a refusal, to locate the source occurrence where the real scan stopped. -/
private def firstBlocked {p q} (pair : CheckedProbePair p q) : Option Nat := do
  let x := ScalarSchedule.slots pair
  let i ← x.source.find? fun i =>
    !(ScheduleFrontier.scan (ScalarSchedule.effects pair) x.rank {} (x.source.take (i+1)))
  x.sourceKeys[i]?

private def observe {s : GraphState} (c : Case) (flag : Bool) (a : BatchAttempt s)
    (legacy : Except Refusal Strength) (scalar : Except String Strength) : IO Unit := do
  let p := a.pair
  let src := List.range (if c.name == "snapshot" then 3 else 7)
  let left := src.filter (!c.moved.contains ·)
  let dep := "main/values.mjs"
  let entry := if c.name == "snapshot" then "snapshot.mjs" else "entry.mjs"
  let owners := a.program.modules.map fun m => (m.name, m.body.map Prod.fst, m.imports.map (·.source))
  let back := if c.name == "early" then [entry] else []
  unless owners == [(entry, left, [dep]), (dep, c.moved, back)] &&
      source p == src && target p == c.moved ++ left do throw (IO.userError s!"{c.name}: layout {owners}")
  let before ← beforeValue p.before
  let after ← beforeValue p.after
  let old := match legacy with | .ok k => k.label | .error r => r.reason
  let new := match scalar with | .ok k => k.label | .error r => r
  IO.println s!"{c.name} retain={flag} owners={owners} order={target p} legacy={old} scalar={new} before={before}->{after}"
  unless before == "10" && after == c.snapshot do throw (IO.userError "unexpected snapshot or startup outcome")
  -- A separate witness on the actual rows, never a replacement for either verdict.
  let whole := ArithmeticPlacement.check? p.before.ready (sourceRows p) (targetRows p)
  match whole with
  | some ⟨h⟩ =>
    have _eval := h.runs
    have _machine := h.machine
    IO.println "  legacy arithmetic trace covers both runners"
  | none => IO.println "  no whole arithmetic trace"
  match c.legacyFailure, legacy with
  | none, .ok .allOutcomes => pure ()
  | some (i,j), .error r =>
    unless r.scheduleFailure.isSome && r.reason.contains s!"cannot exchange units {i} and {j};" do
      throw (IO.userError r.reason)
  | _, _ => throw (IO.userError s!"unexpected legacy verdict {old}")
  match c.blocked, scalar with
  | none, .ok .allOutcomes => pure ()
  | some i, .error "conflicting schedule" =>
    unless firstBlocked p == some i do throw (IO.userError "wrong first blocked occurrence")
    IO.println s!"  first blocked occurrence={i}"
  | _, _ => throw (IO.userError s!"unexpected scalar verdict {new}")

/-- Supply the shared authored loader and fixed-attempt comparison. A row cannot be supplied
without the inspection equation for this exact batch, candidate, and flag. -/
def run (load : String → String → IO (GraphState × Operation))
    (compare : ∀ {s : GraphState} {ms imports order flag} {a : BatchAttempt s},
      s.inspectBatch [] ms imports order flag = .ok a →
      Except Refusal Strength × Except String Strength) : IO Unit := do
  for c in cases do
    let entry := if c.name == "snapshot" then "snapshot.mjs" else "entry.mjs"
    let (s, op) ← load entry (c.name ++ ".yaml")
    let .batch ms imports order := op | throw (IO.userError "expected batch")
    for flag in [false,true] do
      match seen : s.inspectBatch [] ms imports order flag with
      | .error r => throw (IO.userError r.reason)
      | .ok a =>
        let (old, new) := compare seen
        observe c flag a old new
  let (s, op) ← load "entry.mjs" "split.yaml"
  let .batch ms imports order := op | throw (IO.userError "expected split batch")
  for flag in [false,true] do
    let .error r := s.inspectBatch [] ms imports order flag | throw (IO.userError "expected pre-motion refusal")
    let .error old := s.batchVerdict [] ms imports order flag | throw (IO.userError "legacy accepted")
    unless old.reason == r.reason && r.reason == "move 1: unit 5 would introduce an assignment to imported binding balance" do
      throw (IO.userError r.reason)
    IO.println s!"split retain={flag} before motion: {r.reason}"

end EsmSplit.Approaches.Operations.ArithmeticOrderCases

end

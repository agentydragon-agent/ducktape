module

import Operations.CorpusBatchFixture
import Operations.ScalarSchedule
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit EsmSplit.Approaches.Operations

private def observe (p : Program) : Except String (List Float) := do
  let l := (← checkLink p).forWorld ScalarStartup.world []
  let vars ← EntryExports.resolve p.entry l.linked
  let .ok () t := Machine.runProgram ScalarStartup.world [] 128 p | throw "non-normal startup"
  unless t.jobs.isEmpty do throw "pending jobs"
  ["calls", "snapshot", "marker", "answer"].mapM fun x => do
    let some addr := vars.lookup x | throw x
    let some (.num v) := (t.cellAt addr).bind (·.value) | throw x
    return v

/-- Inspect the actual closure at the reached call, on each side of the move.
Its free binding must name the same live cell that the snapshot reads. -/
private def checkCut (p : Program) (captures : List String) (before after : Float) : Except String Unit := do
  let l := (← checkLink p).forWorld ScalarStartup.world []
  let rows := unitsOf l.linked
  let some snap := rows.find? (·.id == 2) | throw "missing snapshot"
  let .decl .const "snapshot" (.var "calls") := snap.stmt | throw "different snapshot read"
  let some counter := snap.env.vars.lookup "calls" | throw "missing counter"
  let some call := rows.find? (·.id == 4) | throw "missing call"
  let .decl .const "answer" (.call (.var "twice") []) := call.stmt | throw "different initializer"
  let .ok () reached := Machine.runUnits 128 (rows.takeWhile (·.id != 4)) l.ready | throw "prefix stopped"
  let some ⟨some (.num v), true⟩ := reached.cellAt counter | throw "expected live mutable counter"
  let some callee := call.env.vars.lookup "twice" | throw "missing callee binding"
  let some (.obj addr) := (reached.cellAt callee).bind (·.value) | throw "expected live callee"
  let some obj := reached.objAt addr | throw "missing callee object"
  let some (.closure f env _) := obj.code | throw "expected local closure"
  unless obj.proxy.isNone && f.free.eraseDups == captures &&
      (captures.isEmpty || env.vars.lookup "calls" == some counter) do throw "different closure capture"
  let .ok () next := Machine.runUnits 128 [call] reached | throw "initializer stopped"
  let some ⟨some (.num v'), true⟩ := next.cellAt counter | throw "lost counter"
  unless v == before && v' == after && next.jobs.isEmpty do throw s!"counter {v} -> {v'}"

private def run (root : System.FilePath) (file config : String) : IO Unit := do
  let (s, .batch moves imports order) ← CorpusBatchFixture.load root file config [.ecmascript]
    | throw (IO.userError "expected batch")
  let some top := s.nodes[1]? | throw (IO.userError "expected row 1")
  let .statement (.declaration (.function_ f)) := top.item | throw (IO.userError "expected function")
  let #[part] := s.parts | throw (IO.userError "expected standalone entry")
  let summaries ← IO.ofExcept part.summaries.get
  let captures := if file == "constant.mjs" then [] else ["calls"]
  let writes := file == "write.mjs"
  let readOnly := file == "capture.mjs"
  let before : Float := if readOnly then 3 else 0
  let after : Float := if writes then 1 else before
  let answer : Float := if readOnly then 3 else 42
  let expected := [after, before, 1, answer]
  let crossed := config == "unsafe.yaml"
  let changed := config != "config.yaml"
  let ids := if crossed then [0,1,4,2,3] else if changed then [0,1,2,4,3] else [0,1,2,3,4]
  let #[_, fn, snap, _, call, _] := summaries | throw (IO.userError "unexpected unit inventory")
  -- These summaries guide planning. A callee's assignment is absent from the call row.
  unless f.opaqueCaptures == some captures.toArray && fn.lazy == captures &&
      fn.assigns == (if writes then ["calls"] else []) && snap.eager == ["calls"] &&
      call.eager == ["twice"] && call.writes.isEmpty do throw (IO.userError "unexpected source annotation")
  IO.ofExcept (checkCut s.installed captures before after)
  unless (← IO.ofExcept (observe s.installed)) == expected do throw (IO.userError "wrong source exports")
  for retain in [false, true] do
    match _seen : s.inspectBatch [] moves imports order retain with
    | .error why => throw (IO.userError why.reason)
    | .ok a =>
      let legacy := a.resume.get
      let scalar := (ScalarSchedule.check a.pair).map fun _ => Strength.allOutcomes
      let orderBefore := AlignedScalarRows.source a.pair
      let orderAfter := AlignedScalarRows.target a.pair
      unless orderBefore == [0,1,2,3,4] && orderAfter == ids do throw (IO.userError "different linked order")
      let rows := AlignedScalarRows.sourceRows a.pair
      unless (rows.map (fun u => (ScalarSchedule.effect u).isSome)) == [true,false,false,true,false] do
        throw (IO.userError "different effect classification")
      let old ← match legacy with
        | .ok k =>
          unless k == (if crossed then .upToStop else .allOutcomes) && (!crossed || captures.isEmpty) do
            throw (IO.userError s!"unexpected old strength {k.label}")
          pure k.label
        | .error why =>
          let some failure := why.scheduleFailure | throw (IO.userError why.reason)
          unless crossed && !captures.isEmpty && failure.movedUnits.map (·.id) == [4] &&
              failure.crossedUnits.map (·.id) == [2,3] do throw (IO.userError why.reason)
          pure "schedule refusal"
      let new ← match scalar with
        | .error why =>
          unless changed && why == "conflicting schedule" do throw (IO.userError why)
          pure why
        | .ok k =>
          unless !changed && k == .allOutcomes do throw (IO.userError "unexpected scalar success")
          pure k.label
      IO.ofExcept (checkCut a.candidate captures before after)
      let target ← IO.ofExcept (observe a.candidate)
      let snapshot := if writes && crossed then after else before
      unless target == [after, snapshot, 1, answer] do throw (IO.userError s!"wrong candidate exports: {target}")
      IO.println s!"{file}/{config} retain={retain} order={ids} captures={captures} counter={before}->{after} snapshot={before}/{snapshot} legacy={old} scalar={new}"

public def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "expected fixture path")
  for file in ["constant.mjs", "capture.mjs", "write.mjs"] do
    for config in ["config.yaml", "safe.yaml", "unsafe.yaml"] do run path file config

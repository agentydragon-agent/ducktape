module

import Operations.Graph
import Operations.ScalarStartup
import EsmSplit.ModuleFiles

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def view (cell : Addr) (r : Res w Unit) : String := Id.run do
  let state (tag : String) (s : State w) :=
    let position := match (s.cellAt cell).bind Binding.value with
      | some (.obj a) => s!"obj({a.region},{a.index})"
      | some .undef => "undefined"
      | none => "absent"
      | _ => "other"
    s!"{tag}; region={s.region}; Position={position}; jobs={s.jobs.size}"
  match r with
  | .fuel => return "fuel"
  | .violated p => return "violated: " ++ p
  | .ok () s => return state "ok" s
  | .throw _ s => return state "throw" s
  | .unknown why s => return state ("unknown " ++ why.message) s

private def installed (cell : Addr) : Res w Unit → Bool
  | .unknown _ s => (s.cellAt cell).bind Binding.value == some (.obj ⟨36,0⟩)
  | _ => false

private def offset (s : State w) : Option Addr := do
  let f ← s.objAt ⟨36,0⟩
  let .data (.obj proto) .. ← f.props.lookup (.str "prototype") | none
  let o ← s.objAt proto
  let .data (.obj method) .. ← o.props.lookup (.str "offset") | none
  guard ((s.objAt method).bind Obj.code).isSome
  return method

private def exercise (p q : Program) (pair : CheckedProbePair p q) (host : World) (stops : Bool) : IO Unit := do
  let w := HostPremises.ecmascript.specialize host
  let ⟨admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
    (HostPremises.ecmascript.satisfied_specialize host) [.ecmascript])
  let l := pair.before.forWorld w []
  let r := pair.after.forWorld w []
  let ls := unitsOf l.linked
  let rs := unitsOf r.linked
  let moved := [22,23,35,36,37,38]
  unless ls.length == 446 && ls.map (·.id) == List.range ls.length &&
      rs.map (·.id) == moved ++ ((List.range ls.length).filter fun i => !moved.contains i) do
    throw (IO.userError s!"unexpected linked orders: {ls.length}, {(rs.take 39).map (·.id)}")
  let some cell := (ls.find? (·.id == 35)).bind (·.env.vars.lookup "Position") |
    throw (IO.userError "no Position cell")
  unless (rs.find? (·.id == 35)).bind (·.env.vars.lookup "Position") == some cell do
    throw (IO.userError "redirected Position")
  for (rows,ready,prog,movedFirst) in [(ls,l.ready,p,false),(rs,r.ready,q,true)] do
    for us in [rows.take 39,rows] do
      -- Checking fuel 2541 rules out any smaller distinguishing fuel in
      -- this world: the machine's bound is monotone even on suspensions.
      match short : Machine.runUnits 2541 us ready with
      | .fuel =>
        have _smaller (n : Nat) (le : n ≤ 2541) : Machine.runUnits n us ready = .fuel :=
          (Machine.Suspending.runUnits_le le us ready).elim id (·.trans short)
        pure ()
      | _ => throw (IO.userError "expected exhaustion at 2541")
      let run := Machine.runUnits 2542 us ready
      IO.println s!"{us.length} rows at 2542 (moved={movedFirst}): {view cell run}"
      match stops, run with
      | true, .unknown why s =>
        unless why.message == "host value %Object.hasOwn% is inspected" && s.region == 30 &&
            s.jobs.isEmpty && ((s.cellAt cell).bind Binding.value) ==
              some (if movedFirst then .obj ⟨36,0⟩ else .undef) &&
            (offset s).isSome == movedFirst do
          throw (IO.userError "wrong stopped row, Position or prototype.offset")
      | false, .ok () s =>
        unless (s.cellAt cell).bind Binding.value == some (.obj ⟨36,0⟩) && (offset s).isSome do
          throw (IO.userError "location initialization failed in the reference host")
      | _, _ => throw (IO.userError "unexpected outcome at 2542")
    let .fuel := beforeJobs w [] 2541 prog | throw (IO.userError "full checkpoint finished early")
  if stops then
    let .isFalse different := decEq (installed cell (beforeJobs w [] 2542 p))
        (installed cell (beforeJobs w [] 2542 q)) | throw (IO.userError "missing checkpoint counterexample")
    have _refuted : ¬ (∀ host, HostPromise.Worlds [.ecmascript] host → ∀ d n,
        beforeJobs host d n p = beforeJobs host d n q) :=
      fun same => different (congrArg (installed cell) (same w admitted [] 2542))

public def main (args : List String) : IO Unit := do
  let [path] := args | throw (IO.userError "expected Acorn bundle")
  let parsed ← EsmSplit.ModuleFiles.loadModule path
  let entry := "entry.mjs"
  let file ← IO.ofExcept (GraphModule.fromAST entry parsed.program parsed.writtenImports parsed.constructorOffsets)
  let ps := [HostPromise.ecmascript]
  let input ← IO.ofExcept (({absentKeys := HostPromise.importMetaAbsentKeys ps} : GraphInput).push file)
  let state ← IO.ofExcept (GraphState.init ps entry (input.finishLowering entry))
  let ws := "whitespace.mjs"
  let loc := "location.mjs"
  let moved := [⟨entry,ws,[22,23],.exact []⟩, ⟨entry,loc,[35,36,37,38],.exact [ws]⟩]
  let c ← IO.ofExcept ((state.inspectBatch [] moved [(entry,[ws,loc])] .checked false).mapError (·.reason))
  exercise state.installed c.candidate c.pair World.probe true
  exercise state.installed c.candidate c.pair ECMAScriptStartup.world false

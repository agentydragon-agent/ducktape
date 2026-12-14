module

import Operations.LiveClosureSource
import EsmSplit.ESTreeEmit
import EsmSplit.ModuleFiles

open EsmSplit EsmSplit.Approaches.Operations ModuleFiles CoreJS
open EsmSplit.Approaches.Operations.LiveClosureSource

private def entry := "entry.mjs"
private def target := "parts/factory.mjs"
private def left := "function () { /* 🌱 L */ return 7; }"
private def right := "function () { /* 🌱 R */ return 7; }"

private def fixture (tail : String) : Except String CallableReceiver.Plan :=
  let source := "function marker() {} function factory(){return [" ++ left ++ "," ++ right ++ "];}" ++
    "const pair = factory(); let current = pair[0]; const alias = current; current = pair[1];" ++
    "if (marker.name !== 'shown') throw 'display';" ++ tail
  CallableReceiver.prepare [(entry, source)] entry
    [.move ⟨entry, target, [1], .exact []⟩, .rename ⟨entry, "marker", "shown"⟩]

private def exercise :=
  "let order = ''; const saved = alias.toString;" ++
  "const box = { get value(){ order += 'g'; return current; } };" ++
  "const a = alias.toString(); const b = box.value.toString((order += 'a', current = alias));" ++
  "if (a !== '" ++ left ++ "' || b !== '" ++ right ++ "' || order !== 'ga') throw 'explicit';" ++
  "pair[1].valueOf = function(){order += 'v'; return this;};" ++
  "const c = pair[1] + (order += 'r', '!');" ++
  "if (c !== b + '!' || order !== 'garv') throw 'implicit';" ++
  "alias.toString = function(){order += 'o'; return this === alias ? 'override' : 'wrong';};" ++
  "const d = alias + ''; if (d !== 'override' || order !== 'garvo') throw 'override';" ++
  "pair[1].other = saved; const e = pair[1].other();" ++
  "if (e === b) throw 'verified';"

/-- Near misses at the interception point itself. Use a real closure with a
verified site; a proxy cannot borrow its target's source and a changed
intrinsic cannot use its old address as authority. -/
private def checkDispatch {plan tree} (view : View plan tree) (state : State World.probe) : IO Unit := do
  for (objects, region) in state.heap.toList.zipIdx do
    for (obj, index) in objects.toList.zipIdx do
      let some (.closure f ..) := obj.code | continue
      unless f.sourceSite == some (1, 2) do continue
      let addr : Addr := ⟨region, index⟩
      let invoke := fun receiver => dispatch view 1 (.obj functionToString) (.obj receiver) []
      let .ok (.str (.text text)) _ := invoke addr state | throw (IO.userError "missing control closure")
      unless text == left do throw (IO.userError "wrong dispatch string")
      let .fuel := dispatch view 0 (.obj functionToString) (.obj addr) [] state |
        throw (IO.userError "source bypassed fuel")
      let .ok proxy withProxy := alloc { proto := none, props := [], kind := .proxy ⟨addr, addr, true⟩ } state |
        throw (IO.userError "proxy allocation failed")
      let .unknown (.model "unsupported Proxy internal method") _ := invoke proxy withProxy |
        throw (IO.userError "proxy borrowed the target source")
      let .ok () changed := writeObj functionToString (fun method => { method with code := obj.code }) state |
        throw (IO.userError "method mutation failed")
      let .unknown (.model "unverified Function.prototype.toString") _ := invoke addr changed |
        throw (IO.userError "accepted stale intrinsic address")
      return
  throw (IO.userError "did not reach a checked sibling")

private def check (root : System.FilePath) (label tail : String) (positive : Bool) : IO Unit := do
  let plan ← IO.ofExcept (fixture tail)
  let parts ← plan.final.checked.parts.mapM fun part => do
    let programs ← IO.ofExcept (ESTreeEmit.corePrograms ⟨part.file.name, part.modules⟩
      plan.final.nodes part.file.source (some part.file.name) part.renames.display)
    pure ({ programs, source := part.file.source, sourceNodes := part.file.nodes,
            renames := part.renames } : OutputPart)
  let verdict ← certifyOutput parts (root / label) (root / "work") fun tree => do
    let some view := view? plan tree [(1, 2), (1, 3)] | throw (IO.userError "missing graph evidence")
    let .unknown .. := runProgram World.probe plan.final.startupDisplay 200 plan.initial.installed |
      throw (IO.userError s!"{label}: stock control did not stop")
    let (original, staged) ← IO.ofExcept (replay view 200)
    for result in [original, staged] do
      match result with
      | .throw (.str (.text why)) state =>
        unless positive && why == "verified" do throw (IO.userError s!"{label}: threw {why}")
        checkDispatch view state
      | .unknown reason _ =>
        unless !positive && reason == .model "unverified ordinary callable source" do
          throw (IO.userError s!"{label}: {reason}")
      | _ => throw (IO.userError s!"{label}: unexpected completion")
    if positive then
      let some missing := view? plan tree [(1, 3)] | throw (IO.userError "missing negative control")
      let (.unknown (.model "unverified ordinary callable source") _,
           .unknown (.model "unverified ordinary callable source") _) ← IO.ofExcept (replay missing 200) |
        throw (IO.userError "missing evidence did not stop both runs")
    pure (.ok ())
  IO.ofExcept verdict

public def main : IO Unit := IO.FS.withTempDir fun root => do
  check root "live" exercise true
  check root "opaque" "async function deferred(){await 0;} const text = deferred.toString();" false
  check root "wrong-receiver" "const o = { f: alias.toString }; const text = o.f();" false

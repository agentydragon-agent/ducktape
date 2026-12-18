module

import Operations.AlignedScalarFixture
import Operations.HoistScope
import Operations.ScalarStartup

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations AlignedScalarFixture

/-- Both owners bind the same names, to different cells. Their declarations
alternate in original ID order but startup runs each module as authored. -/
private def layout (n : Nat) (redirect : Bool) : Except String Program := do
  let owners := fun (parity : Nat) (value : String) =>
    let ids := (List.range n).map fun j => 2*j + parity
    let text := "const cell = " ++ value ++ ";" ++
      String.join (((List.range n).drop 1).map fun j => s!"const pad{j} = {j};") ++
      (if parity == 0 then
        "function read() { return cell; } export function get() { return read(); }"
       else "const spacer = 0; export function get() { return cell; }")
    (ids ++ [2*n + parity, 2*n + 2 + parity], text)
  let (left, a) := owners 0 "3"
  let (right, b) := owners 1 "7"
  let read := if redirect then "first()" else "second()"
  decode [("main.mjs", [2*n+4],
    "import {get as first} from './a.mjs'; import {get as second} from './b.mjs';" ++
    "export const result = 100 * first() + " ++ read ++ ";"),
    ("a.mjs", left, a), ("b.mjs", right, b)]

/-- Run the same admitted machine and drain from either checked linker.
The candidate's link equation is supplied by the universal theorem. -/
private def startup (p : Program) (candidate : Bool) (fuel : Nat) :
    Except String (MachineStartup.Evidence [.ecmascript] p ScalarStartup.world [] fuel) := do
  let probe ← if candidate then checkLinkUsing p (HoistScope.link p) (HoistScope.link_eq p)
    else checkLink p
  let link := probe.forWorld ScalarStartup.world []
  let ⟨world⟩ ← HostPromise.admitStartup
    (HostPremises.ecmascript.satisfied_specialize ECMAScriptStartup.world) link.ready [.ecmascript]
  match steps : Machine.runUnits fuel (unitsOf link.linked) link.ready with
  | .ok () evaluated =>
    match drain : Machine.drainJobs fuel fuel evaluated with
    | .ok () final => return ⟨world.admitted, link, evaluated, final, steps, drain⟩
    | _ => throw "drain failed"
  | _ => throw "evaluation failed"

private def sample (n : Nat) (fast redirect : Bool) : IO Unit := do
  let p ← IO.ofExcept (layout n redirect)
  let run ← IO.ofExcept (startup p fast (n+128))
  let _normal := run.normal
  let exports ← IO.ofExcept (EntryExports.resolve p.entry run.linked.linked)
  let some dest := exports.lookup "result" | throw (IO.userError "missing result")
  let .ok v _ := readCell dest run.final | throw (IO.userError "uninitialized result")
  unless v == (if redirect then .num 303 else .num 307) do
    throw (IO.userError "captured the wrong owner or returned the wrong value")

private def shadow : IO Unit := do
  let a : Addr := ⟨1,0⟩
  let b : Addr := ⟨2,0⟩
  let old := (ScopeIndex.of [("x",a),("x",b)] none).val
  let reused := (ScopeIndex.of old.vars (some old)).val
  let changed := (ScopeIndex.of [("x",b),("x",a)] (some old)).val
  unless reused.map["x"]? == some a && changed.map["x"]? == some b &&
      changed.map["missing"]? == none do throw (IO.userError "shadowing lost on fallback")

public def main (args : List String) : IO Unit := do
  match args with
  | [mode, size] =>
    let some n := size.toNat? | throw (IO.userError "expected a row count")
    if n == 0 then throw (IO.userError "expected at least one declaration")
    match mode with
    | "candidate" => sample n true false
    | "reference" => sample n false false
    | _ => throw (IO.userError "expected candidate or reference")
  | _ =>
    shadow
    for fast in [false, true] do
      sample 8 fast false
      sample 8 fast true

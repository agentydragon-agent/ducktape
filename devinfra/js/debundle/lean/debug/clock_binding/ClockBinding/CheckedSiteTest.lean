module

import ClockBinding.Consumer
import EsmSplit.CoreJS.SyntaxMatch
import EsmSplit.ModuleFiles
import Operations.Graph

open CoreJS CoreJS.LinkedBehavior CoreJS.HoistedFunctionLink
open EsmSplit.Approaches.Operations ClockBinding

private def parse (source : String) : IO GraphState := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let file ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push file)
  IO.ofExcept (GraphState.init [] "entry.mjs" input)

private def splitSeed : MoveOperation :=
  {source := "entry.mjs", target := "seed.mjs", units := [0]}

/-- The initial realm heap and the opaque startup references are distinct
sources of evidence. Do not turn a heap address into a host identity. -/
private def boundary (p q : Program) : IO Unit := do
  let w := HostPremises.ecmascript.specialize (Startup.world {})
  let linked := (← IO.ofExcept (checkLink p)).forWorld w []
  let s := linked.ready
  let some global := s.objAt globalObject | throw (IO.userError "missing global object")
  let some (.data (.obj date) true false true) := global.props.lookup (.str "Date")
    | throw (IO.userError "missing Date own data descriptor")
  let some owner := s.objAt date | throw (IO.userError "missing Date object")
  let some (.data (.obj method) true false true) := owner.props.lookup (.str "now")
    | throw (IO.userError "missing now own data descriptor")
  unless s.objAt method |>.isSome do throw (IO.userError "missing clock object")
  let .ok (.host receiver) bound := readObservedRef (.binding "Date") s
    | throw (IO.userError "missing Date host binding")
  let .ok (.host callee) atCall := hostMember receiver "now" bound
    | throw (IO.userError "missing now host member")
  unless receiver == "Date" && callee == IntrinsicName.dateNow do
    throw (IO.userError "unexpected startup identities")
  let msg := Told.host callee (.host receiver) [] false
  unless !hostAnswers atCall callee (.host receiver) [] &&
      (Startup.startFunction {} msg atCall.world.state.toWindow).isNone do
    throw (IO.userError "clock did not reach the ECMAScript dispatcher")
  let .unknown (.model _) _ := readHostOwnProperty receiver (.str "now") atCall
    | throw (IO.userError "review whether the host can now supply a live descriptor")
  for program in [p, q] do
    let .unknown (.world reason) _ := runProgram w [] 4 program
      | throw (IO.userError "expected a host stop at the clock, not a fuel stop")
    unless reason == "Date.now exhausted the deployment input" do throw (IO.userError reason)

private def rejectSwap : IO Unit := do
  let state ← parse "const seed = Date.now(); export const stamp = Date.now();"
  let p := state.installed
  let swapped := {p with modules := p.modules.map fun m => {m with body := m.body.reverse}}
  match checkMoveSchedule [] p swapped with
  | .error _ => pure ()
  | .ok _ => throw (IO.userError "accepted opposite clock order")

private def check (p q : Program) (links : OrderedLinks p q) : IO Unit := do
  unless q.modules.length == 2 do throw (IO.userError "expected the seed module and its importing entry")
  boundary p q
  let probe ← IO.ofExcept (checkLink p)
  let linked := probe.forWorld World.probe []
  if root : linked.ready.region = 0 then
    match cut : executableUnits linked with
    | [(id, .decl .const x init, env), (uid, .decl .const result (.var alias), consumer)] =>
      let some ⟨eq⟩ := SyntaxMatch.exprEq init ClockBinding.now
        | throw (IO.userError "the initializer did not lower to a direct Date.now call")
      match target : env.vars.lookup x, dest : consumer.vars.lookup result with
      | some a, some b =>
        match fresh : probe.ready.cellAt a, empty : probe.ready.cellAt b with
        | some ⟨none, false⟩, some ⟨none, false⟩ =>
          if cells : consumer.vars.lookup alias = some a ∧ b.region ≠ a.region then
            match route : hostAnswers probe.ready IntrinsicName.dateNow (.host "Date") [],
                declined : Startup.startFunction {} message {} with
            | false, none =>
              have _normalForEveryIndexedService := contracted links probe root
                (env := env) (consumer := consumer) (id := id) (useId := uid)
                (x := x) (alias := alias) (result := result)
                (by rw [← eq]; exact cut) target fresh cells.1 dest empty cells.2 route declined
              pure ()
            | _, _ => throw (IO.userError "unexpected clock dispatch")
          else throw (IO.userError "consumer must read the seed into a separate region")
        | _, _ => throw (IO.userError "expected two fresh immutable cells")
      | _, _ => throw (IO.userError "missing linked cells")
    | _ => throw (IO.userError "expected a clock initializer followed by its consumer")
  else throw (IO.userError "link did not reach the root region")

public def main : IO Unit := do
  rejectSwap
  let state ← parse "const seed = Date.now(); export const result = seed;"
  match accepted : state.apply (.move splitSeed) [] with
  | .error refusal => throw (IO.userError refusal.reason)
  | .ok moved =>
    if ordered : (moved.layout.proof matches .ordered _) = true then
      check state.installed moved.layout.installed (GraphState.apply_orderedLinks accepted ordered)
    else throw (IO.userError "expected an ordered link")

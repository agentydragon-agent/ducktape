module

import Operations.StartupTransfer
import EsmSplit.CoreJS.Runtime.ECMAScript.Startup
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def checkDelivery {p : Program} {w : World} {d : Display}
    (link : CheckedLink p w d) (answer : Float) : IO Unit := do
  let cells ← IO.ofExcept (EntryExports.resolve p.entry link.linked)
  let some live := cells.lookup "live" | throw (IO.userError "missing live")
  let some result := cells.lookup "result" | throw (IO.userError "missing result")
  let trace := machineTrace 256 0 (unitsOf link.linked) link.ready
  let .normal _ paused := trace
    | throw (IO.userError "startup stopped")
  let [.reaction _ none (some _) (.num 2)] := paused.jobs.toList
    | throw (IO.userError "missing the pending await")
  let .ok .undef _ := readCell live paused | throw (IO.userError "the job ran too early")
  let .ok (.obj promise) _ := readCell result paused | throw (IO.userError "missing promise")
  let .fuel := Machine.drainJobs 256 0 paused
    | throw (IO.userError "a nonempty queue completed with zero job budget")
  let out := trace.finish 256
  unless OrderedMachine.observed cells live result promise (.num answer) (.num answer) out do
    throw (IO.userError "wrong resumed write or promise settlement")

-- With only one tick an await statement can stop before the inert
-- declaration would return. The same filtered schedule is not enough.
private def tinyBounds : IO Unit := do
  let pause : Nat × Stmt := (0, .expr (.prim (.await .discard) [.var "x"]))
  let idle : Nat × Stmt := (1, .varDecl "x")
  -- Both filtered lists are empty, but only one original list is empty.
  let empty := Program.single []
  let inert := Program.single [.varDecl "x"]
  let boundary ← IO.ofExcept (checkProbePair empty inert)
  if (checkLinkBoundary boundary).isOk then
    throw (IO.userError "accepted an empty schedule against an inert row")
  for fuel in [0, 1] do
    let .ok () _ := beforeJobs World.probe [] fuel empty
      | throw (IO.userError "empty schedule failed before the drain")
    let .fuel := beforeJobs World.probe [] fuel inert
      | throw (IO.userError "inert row finished below two ticks")
  let later : Nat × Stmt := (2, .expr .undef)
  let program (body : List (Nat × Stmt)) : Program :=
    ⟨"entry", [⟨"entry", [], body, []⟩]⟩
  let p := program [pause, idle, later]
  let q := program [idle, pause, later]
  let allFuel (p target : Program) : IO (Option (PLift (SameScheduleFrom 0 p target))) := do
    let pair ← IO.ofExcept (checkProbePair p target)
    let saved ← IO.ofExcept ((checkOrderedPair pair).mapError (·.reason))
    return saved.allFuel?
  -- Only enter the operand or body. A throw inside a block, a loop
  -- test and iterator acquisition must all wait until a later tick.
  -- Put the inert unit first on one side so the heads cannot match.
  let heads : List Stmt := [.expr (.num 1), .expr (.str "a"), .expr (.unary .void (.num 0)),
    .expr (.call (.var "x") []), .ite (.bool true) (.block []) (.block []),
    .tryFinally (.throw (.num 1)) (.block []), .labelScope "out" (.breakTo "out"),
    .block [.throw (.num 1)], .loop [] (.var "absent") .undef (.block []) false,
    .forOf .var (.object []) .null (.block []), .opaque 0 [] [] [] (.closures [])]
  for head in heads do
    let left := program [(0, head), idle]
    let right := program [idle, (0, head)]
    let some ⟨same⟩ ← allFuel left right | throw (IO.userError "lost a pure first transition")
    have _one := same.run World.probe [] (fuel := 1) (by decide)
    let .fuel := Machine.runProgram World.probe [] 1 left
      | throw (IO.userError "first tick reached the body")
  let moved := program [pause, later, idle]
  let some ⟨same⟩ ← allFuel p moved | throw (IO.userError "lost the common first await")
  have _one := same.run World.probe [] (fuel := 1) (by decide)
  let .unknown .. := Machine.runProgram World.probe [] 1 moved
    | throw (IO.userError "moved suffix changed the first-tick stop")
  let pair ← IO.ofExcept (checkProbePair p q)
  let order ← IO.ofExcept ((checkOrderedPair pair).mapError (·.reason))
  let .fromTwo ev := order.machine.get | throw (IO.userError "expected only the offset proof")
  if order.allFuel?.isSome then throw (IO.userError "ignored an inert row before the first await")
  if OrderedMachine.pureStart (unitsOf pair.before.linked) then
    throw (IO.userError "claimed every bound after dropping an inert row")
  let .unknown .. := Machine.runProgram World.probe [] 1 p
    | throw (IO.userError "expected the top-level pause to stop")
  let .fuel := Machine.runProgram World.probe [] 1 q
    | throw (IO.userError "inert row did not consume the tick")
  have _offset := ev.schedule pair World.probe [] 0
  have _exact := ev.ends pair World.probe []
  let .unknown .. := Machine.runProgram World.probe [] 2 q
    | throw (IO.userError "missing the same stop after the inert row")

private def firstHead (source : String) (unit : Nat)
    (check : State World.probe → LinkedUnit → LinkedUnit → IO Unit) : IO Unit := do
  let parsed ← IO.ofExcept (NativeJs.resolveSource source)
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [] entry.name input)
  let op := Operation.move ⟨entry.name, "worker.mjs", [unit], .exact []⟩
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let .ordered saved := next.layout.proof | throw (IO.userError "expected an ordered move")
  let pair ← IO.ofExcept next.savedLinks
  let a :: _ := unitsOf pair.before.linked | throw (IO.userError "missing source head")
  let b :: _ := unitsOf pair.after.linked | throw (IO.userError "missing candidate head")
  check pair.before.ready a b
  let some ⟨same⟩ := saved.allFuel? | throw (IO.userError "lost first-tick agreement")
  have _one := same.run World.probe [] (Nat.zero_le 1)

/-- BlockDeclarationInstantiation (#sec-blockdeclarationinstantiation)
allocates a local binding on the first tick. Move the block into a
different scope, or move an inert declaration ahead of the block. -/
private def firstBlock (source : String) (unit : Nat) : IO Unit :=
  firstHead source unit fun ready a b => do
    unless a.stmt matches .block _ do throw (IO.userError "expected a block")
    if unit == 0 then
      unless (b.stmt matches .block _) && a.env != b.env do
        throw (IO.userError "expected a block in a changed scope")
    else
      unless b.stmt.inert do throw (IO.userError "expected an inert row ahead of the block")
    -- The lexical binding requires its cell row, even at one tick.
    if OrderedMachine.pureStart [a] then throw (IO.userError "ignored block allocation")
    let .unknown .. := Machine.runUnits 1 [a] (initialState World.probe 0 [])
      | throw (IO.userError "entered a lexical block without its allocation row")
    let .fuel := Machine.runUnits 1 [a] ready | throw (IO.userError "block entry stopped")

-- Moving an inert var ahead of an opaque block changes the first row but
-- cannot buy the host conversation any fuel. More fuel still permits a stop.
private def firstWorld : IO Unit :=
  firstHead "{ function f() {} f(); } export var x;" 1 fun ready a b => do
    unless (a.stmt matches .opaque _ _ _ _ .world) && b.stmt.inert do
      throw (IO.userError "expected an inert declaration moved ahead of an opaque action")
    let .fuel := Machine.runUnits 1 [a] ready | throw (IO.userError "contacted the host early")
    let .unknown .. := Machine.runUnits 8 [a] ready | throw (IO.userError "lost opaque stop")
    let symbol : LinkedUnit := (a.id, a.stmt, {a.env with this := .symbol (.wellKnown .iterator)})
    let closure : LinkedUnit := (a.id, .opaque 0 [("read", .const)] [] [] (.closures [("read", 0, false)]), a.env)
    for head in [symbol, closure] do
      if (OrderedMachine.fuelAtOne? ready head).isSome then
        throw (IO.userError "ignored a possible stop before the conversation")
      let .unknown .. := Machine.runUnits 1 [head] ready | throw (IO.userError "expected a first-tick stop")

-- An opaque action sees the captured cell even when the rest of the
-- provider's bindings disappear. Equal initial values cannot replace it.
private def opaqueCapture : IO Unit := do
  let values : List (Nat × Stmt) :=
    [(0, .decl .let_ "x" (.num 1)), (1, .decl .let_ "y" (.num 1))]
  for action in [OpaqueRun.world, .closures [("read", 0, false)]] do
    let retained : List (Nat × Stmt) := [(2, .opaque 2 [("read", .const)] [] ["x"] action)]
    let before : Program := ⟨"entry", [⟨"entry", [], values ++ retained, []⟩]⟩
    let split (binding : String) : Program := ⟨"entry", [
      ⟨"provider", [], values, [("x", "x"), ("y", "y")]⟩,
      ⟨"entry", [⟨"provider", [(binding, "x")]⟩], retained, []⟩]⟩
    let pair ← IO.ofExcept (checkProbePair before (split "x"))
    let checked ← IO.ofExcept ((checkOrderedPair pair).mapError (·.reason))
    unless checked.allFuel?.isSome do throw (IO.userError "lost opaque capture")
    let changed ← IO.ofExcept (checkProbePair before (split "y"))
    if (checkOrderedPair changed).isOk then throw (IO.userError "redirected opaque capture")

public def main (args : List String) : IO Unit := do
  tinyBounds
  firstBlock "{ let x = 1; x; } export const x = 2;" 0
  firstBlock "{ let z = 1; z; } export var x;" 1
  firstWorld
  opaqueCapture
  let file :: flags := args | throw (IO.userError "expected an entry file")
  let parsed ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile file))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [.ecmascript] entry.name input)
  let op := Operation.move ⟨entry.name, "values.mjs", [0, 1, 2, 3], .exact []⟩
  let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
  let world := HostPremises.ecmascript.specialize ECMAScriptStartup.world
  let ⟨admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
    (HostPremises.satisfied_specialize HostPremises.ecmascript ECMAScriptStartup.world) next.promises)
  let layout : CheckedSchedule next.promises next.installed next.layout.installed :=
    ⟨← IO.ofExcept next.savedLinks, next.layout.proof⟩
  let left := layout.pair.before.forWorld world next.startupDisplay
  let output := next.layout.installed
  let right := layout.pair.after.forWorld world next.startupDisplay
  let alias := fun (u : LinkedUnit) => u.stmt matches .decl .const "alias" (.var "seed")
  let [a] := (OrderedMachine.active left).filter alias | throw (IO.userError "missing source alias")
  let [b] := (OrderedMachine.active right).filter alias | throw (IO.userError "missing moved alias")
  unless a.env != b.env do throw (IO.userError "the alias did not change scope")
  let result := fun (u : LinkedUnit) => u.stmt matches .decl .const "result" (.call ..)
  let [call] := (OrderedMachine.active left).filter result | throw (IO.userError "missing source call")
  let [moved] := (OrderedMachine.active right).filter result | throw (IO.userError "missing split call")
  unless call.env != moved.env do throw (IO.userError "the call did not change scope")
  let some ⟨ev⟩ := layout.ordered?
    | throw (IO.userError "missing ordered evidence for the changed alias scope")
  if h : (OrderedMachine.pureStart (unitsOf left.linked) && OrderedMachine.pureStart (unitsOf right.linked)) = true then
    have exactRuns := fun n => ev.run left right n (.inr h)
    have _afterDrain := exactRuns 256
    for fuel in [:8] do
      have _small := exactRuns fuel
      let .fuel := Machine.runProgram world next.startupDisplay fuel output
        | throw (IO.userError "short bound completed the asynchronous split")
  else throw (IO.userError "expected exact equivalence for declaration starts")
  let _ ← IO.ofExcept (checkMachineTransfer admitted layout next.startupDisplay 248)
  checkDelivery left 42
  checkDelivery right 42
  -- Redirect only one capture. Both bindings start at 40. After the
  -- job writes twin, changing the uncalled reader leaves startup intact.
  let retained := flags == ["retained"]
  let (localName, other) := if retained then ("twin", "alias") else ("alias", "twin")
  let wrong := { output with modules := output.modules.map fun m =>
    if m.name != entry.name then m else
      { m with imports := m.imports.map fun i =>
        { i with names := i.names.map fun (src, dst) => (if dst == localName then other else src, dst) } } }
  let otherLink ← IO.ofExcept (checkLink wrong)
  let redirected := otherLink.forWorld world next.startupDisplay
  checkDelivery redirected (if retained then 42 else 12)
  if retained then
    let reader := fun (u : LinkedUnit) => u.stmt matches .decl .const "read" (.func _)
    let [u] := (OrderedMachine.active left).filter reader | throw (IO.userError "missing reader")
    let [v] := (OrderedMachine.active right).filter reader | throw (IO.userError "missing split reader")
    let [z] := (OrderedMachine.active redirected).filter reader | throw (IO.userError "missing wrong reader")
    unless u.env != v.env && v.env.vars.lookup "twin" != z.env.vars.lookup "twin" do
      throw (IO.userError "expected a changed scope and a redirected capture")
  if (checkOrderedPair ⟨layout.pair.before, otherLink⟩).isOk then
    throw (IO.userError "accepted a changed capture")

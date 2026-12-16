module

import Operations.StartupTransfer
import Operations.MachineWritableSwap
import EsmSplit.CoreJS.Runtime.ECMAScript.Startup
import NativeJs.Input

open CoreJS CoreJS.LinkedBehavior EsmSplit.Approaches.Operations

private def delivery {p : Program} {w : World} {d : Display}
    (link : CheckedLink p w d) (units : List LinkedUnit) (before answer : Float) : IO Unit := do
  let cells ← IO.ofExcept (EntryExports.resolve p.entry link.linked)
  let some live := cells.lookup "live" | throw (IO.userError "missing live")
  let some result := cells.lookup "result" | throw (IO.userError "missing result")
  let .ok () first := Machine.runUnits 256 (units.take 1) link.ready
    | throw (IO.userError "failed to start the async function")
  let .ok (.obj promise) _ := readCell result first | throw (IO.userError "missing async result")
  unless SuspendExchange.waiting first result promise false do
    throw (IO.userError "no pending activation before the exchange")
  let .ok () paused := Machine.runUnits 256 units link.ready
    | throw (IO.userError "failed to run the remaining initializers")
  unless SuspendExchange.waiting paused result promise false &&
      (paused.cellAt live).bind Binding.value == some (.num before) do
    throw (IO.userError "wrong pre-drain write or continuation")
  unless OrderedMachine.observed cells live result promise (.num answer) (.num answer)
      (Machine.drainJobs 256 256 paused) do
    throw (IO.userError "wrong resumed write or promise settlement")

private def deliveryAlias {p : Program} {w : World} {d : Display}
    (link : CheckedLink p w d) (units : List LinkedUnit) (answer : Float) : IO Unit := do
  let cells ← IO.ofExcept (EntryExports.resolve p.entry link.linked)
  let some result := cells.lookup "result" | throw (IO.userError "missing async result")
  let .ok () first := Machine.runUnits 256 (units.take 1) link.ready
    | throw (IO.userError "failed to start the async function")
  let .ok (.obj promise) _ := readCell result first | throw (IO.userError "missing async promise")
  unless SuspendExchange.waiting first result promise false do
    throw (IO.userError "no pending activation before the alias exchange")
  let .ok () paused := Machine.runUnits 256 units link.ready
    | throw (IO.userError "failed to run the remaining initializers")
  unless SuspendExchange.waiting paused result promise false do
    throw (IO.userError "the alias exchange changed the pending activation")
  let .ok () final := Machine.drainJobs 256 256 paused
    | throw (IO.userError "failed to resume the async function")
  unless (final.objAt promise).bind Obj.promise == some (.fulfilled (.num answer)) do
    throw (IO.userError "wrong alias result after resumption")

public def main (args : List String) : IO Unit := do
  let [file, mode] := args | throw (IO.userError "expected an entry and mode")
  let parsed ← IO.ofExcept (NativeJs.resolveSource (← IO.FS.readFile file))
  let entry ← IO.ofExcept (GraphModule.fromAST "entry.mjs" parsed.program)
  let input ← IO.ofExcept (({} : GraphInput).push entry)
  let graph ← IO.ofExcept (GraphState.init [.ecmascript] entry.name input)
  let aliasCase := mode == "alias" || mode == "lexical"
  let selected := if aliasCase then [0, 1, 2, 4] else [2, 5]
  let imports := if aliasCase then [] else [entry.name]
  let move := Operation.move ⟨entry.name, "values.mjs", selected, .exact imports⟩
  let world := HostPremises.ecmascript.specialize ECMAScriptStartup.world
  let transfer (next : GraphState) (allFuel := false) : IO (CheckedLink next.layout.installed world []) := do
    let layout : CheckedSchedule next.promises next.installed next.layout.installed :=
      ⟨← IO.ofExcept next.savedLinks, next.layout.proof⟩
    let ⟨admitted⟩ ← IO.ofExcept (HostPromise.admitObservations
      (HostPremises.satisfied_specialize HostPremises.ecmascript ECMAScriptStartup.world) next.promises)
    let decision ← IO.ofExcept (decideTransfer admitted layout [] 248)
    if allFuel then
      let .uniform 0 _ _ _ := decision
        | throw (IO.userError "expected an all-budget exchange after suspension")
    else if mode == "constant" then
      let .reached .. := decision
        | throw (IO.userError "expected a reached-state transfer after suspension")
    have _run := decision.run
    return layout.pair.after.forWorld world []
  let original := (← IO.ofExcept graph.originalLink).link
  let left := original.forWorld world []
  let us := OrderedMachine.active left
  if mode == "capture" || mode == "immediate" then
    let [a, b] := us | throw (IO.userError "unexpected region schedule")
    let accepts := fun xs ys => (MachineExchange.checkSchedule? xs ys 248 left.ready).isSome
    let expected := mode == "capture"
    for (xs, ys) in [(us, [b, a]), ([b, a], us)] do
      unless accepts xs ys == expected do
        throw (IO.userError "confused a captured address with a peer read")
      if (MachineExchange.checkFootprintSchedule? [] xs ys 248 left.ready).isSome then
        throw (IO.userError "region exchange bypassed supplied rows")
    return
  if mode == "scalar" then
    let [a, b] := us | throw (IO.userError "unexpected scalar schedule")
    let swap (peer : LinkedUnit) n := (MachineExchange.checkSchedule? [a, peer] [peer, a] n left.ready).isSome
    unless swap b 248 && (MachineExchange.checkSchedule? [b, a] us 248 left.ready).isSome do
      throw (IO.userError "missing independent scalar exchange")
    if swap b 0 then throw (IO.userError "ignored the cost of nested arithmetic")
    let rhs (e : Expr) : LinkedUnit := (b.id, .decl .var "b" e, b.env)
    if swap (rhs (.binary .add (.var "a") (.num 1))) 248 then
      throw (IO.userError "advanced a read ahead of its initializer")
    let abrupt := rhs (.unary .not (.call (.var "fail") []))
    let .throw (.num thrown) _ := Machine.runUnits 256 [abrupt] left.ready
      | throw (IO.userError "expected a throwing operand")
    unless thrown == 7 do throw (IO.userError "wrong throw")
    if swap abrupt 248 then throw (IO.userError "advanced a throwing operand")
    return
  if mode == "computed-key" then
    let [seed, peer, table] := us | throw (IO.userError "unexpected computed key schedule")
    let swapped := [seed, table, peer]
    let accepts := fun xs ys => (MachineExchange.checkSchedule? xs ys 248 left.ready).isSome
    unless accepts us swapped && accepts swapped us do
      throw (IO.userError "refused an independent computed key")
    if accepts [peer, table, seed] [table, peer, seed] then
      throw (IO.userError "advanced a throwing key read in the temporal dead zone")
    for operand in [Expr.var "peer", .assign (.var "peer") (.num 3)] do
      let key := Expr.binary .mul (.var "seed") operand
      let altered : LinkedUnit := (table.id, .decl .const "table" (.obj [.init key (.num 1)]), table.env)
      if accepts [seed, peer, altered] [seed, altered, peer] then
        throw (IO.userError "advanced a computed key across a conflicting read or write")
    return
  if mode == "array-element" || mode == "array-dependency" then
    let [start, seed, peer, array] := us | throw (IO.userError "unexpected lexical array schedule")
    let swapped := [start, seed, array, peer]
    let accepts := fun before after => (MachineExchange.checkSchedule? before after 248 left.ready).isSome
    let uniform := fun before after => (MachineWritableSwap.schedule? original.ready before after).isSome
    if mode == "array-dependency" then
      if accepts us swapped || uniform us swapped || uniform swapped us then
        throw (IO.userError "array crossed its element initializer")
      return
    unless accepts us swapped && accepts swapped us && uniform us swapped && uniform swapped us do
      throw (IO.userError "missing lexical array exchange")
    let op := Operation.move ⟨entry.name, "values.mjs", [1, 2, 4], .exact [entry.name]⟩
    let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
    let _ ← transfer next true
    let some decoy := peer.env.vars.lookup "a" | throw (IO.userError "missing peer cell")
    let redirected : LinkedUnit := (array.id, array.stmt,
      {array.env with vars := ("seed", decoy) :: array.env.vars.filter (·.1 != "seed")})
    if accepts us [start, seed, redirected, peer] || uniform us [start, seed, redirected, peer] then
      throw (IO.userError "accepted a changed array element binding")
    if accepts [start, peer, array, seed] [start, array, peer, seed] ||
        uniform [start, peer, array, seed] [start, array, peer, seed] then
      throw (IO.userError "accepted an array element in the temporal dead zone")
    if (MachineExchange.checkFootprintSchedule? [] us swapped 248 left.ready).isSome then
      throw (IO.userError "lexical array exchange bypassed supplied rows")
    -- The machine takes four transitions per element and six for
    -- declaration, array entry, empty tail, allocation, store and return.
    let .decl _ _ (.arr elems) := array.stmt | throw (IO.userError "expected array declaration")
    let below := 5 + 4 * elems.length
    for order in [[seed, peer, array], [seed, array, peer]] do
      let .fuel := Machine.runUnits below order left.ready | throw (IO.userError "array completed below its fuel bound")
      let .ok () _ := Machine.runUnits (below+1) order left.ready | throw (IO.userError "array exhausted at its fuel bound")
    deliveryAlias left us 42
    deliveryAlias left swapped 42
    return
  if mode == "arrays" || mode == "array-read" then
    let [start, a, b] := us | throw (IO.userError "unexpected array schedule")
    let swapped := [start, b, a]
    unless (MachineExchange.checkSchedule? us swapped 248 left.ready).isSome == (mode == "arrays") do
      throw (IO.userError "wrong array exchange verdict")
    let probe ← IO.ofExcept (checkLink graph.installed)
    let ready := probe.ready
    unless (MachineWritableSwap.schedule? ready [a, b] [b, a]).isSome == (mode == "arrays") do
      throw (IO.userError "wrong uniform array exchange verdict")
    if mode == "array-read" then return
    let op := Operation.move ⟨entry.name, "values.mjs", [1, 3], .exact [entry.name]⟩
    let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
    let right ← transfer next true
    deliveryAlias right (OrderedMachine.active right) 42
    if (MachineWritableSwap.schedule? { ready with heap := #[] } [a, b] [b, a]).isSome ||
        (MachineWritableSwap.schedule? ready [a, b] [b, a] (some [])).isSome then
      throw (IO.userError "uniform exchange ignored missing regions or wrong script")
    -- At the minimum bound the prefix itself exhausts fuel. Its successful
    -- runs still preserve the regions used by the following exchange.
    let .decl kind key _ := start.stmt | throw (IO.userError "expected a linked declaration")
    let earlier : LinkedUnit := (start.id, .decl kind key (.arr [.num 1, .num 2]), start.env)
    let before := [earlier, a, b]
    let after := [earlier, b, a]
    unless (MachineWritableSwap.schedule? ready before after).isSome do
      throw (IO.userError "uniform exchange required a successful prefix")
    -- The last exchange sees a different leading unit. An unchanged throw
    -- after all exchanges does not need a confinement proof.
    let stop : LinkedUnit := (9, .throw (.num 0), start.env)
    let reverse := [b, a, earlier]
    for suffix in [[], [stop]] do
      unless (MachineWritableSwap.schedule? ready (before ++ suffix) (reverse ++ suffix)
          (some [1, 0, 1])).isSome do
        throw (IO.userError "uniform replay refused a reordered prefix")
    if (MachineWritableSwap.schedule? ready before reverse (some [1, 0])).isSome then
      throw (IO.userError "uniform replay accepted an unfinished reversal")
    let .fuel := Machine.runUnits 8 [earlier] ready | throw (IO.userError "expected exhausted prefix")
    if (MachineExchange.checkFootprintSchedule? [] us swapped 248 left.ready).isSome then
      throw (IO.userError "array exchange bypassed supplied rows")
    deliveryAlias left us 42
    return
  if mode == "binding-write" then
    let [seed, write, reader] := us | throw (IO.userError "unexpected binding write schedule")
    let swaps (a b : LinkedUnit) := (MachineExchange.checkSchedule?
      [seed, a, b] [seed, b, a] 248 left.ready).isSome
    unless swaps write reader && swaps reader write do
      throw (IO.userError "refused a deferred read across a binding write")
    if (MachineExchange.checkSchedule? [write, reader] [reader, write] 248 left.ready).isSome then
      throw (IO.userError "ignored a write in the temporal dead zone")
    let some cell := write.env.vars.lookup "trace" | throw (IO.userError "missing trace")
    let alias : LinkedUnit := (reader.id, .decl .const "read" (.var "alias"),
      {reader.env with vars := ("alias", cell) :: reader.env.vars})
    if swaps write alias || swaps alias write then
      throw (IO.userError "moved an immediate read of the same binding")
    return
  if mode == "noop" || mode == "overwrite" then
    let [call, pivot] := us | throw (IO.userError "unexpected var/call schedule")
    let swapped := [pivot, call]
    for (before, after) in [(us, swapped), (swapped, us)] do
      unless (MachineExchange.checkSchedule? before after 248 left.ready).isSome == (mode == "noop") do
        throw (IO.userError "wrong var/call exchange verdict")
    if mode == "overwrite" then return
    if (MachineExchange.checkFootprintSchedule? [] us swapped 248 left.ready).isSome then
      throw (IO.userError "var/call exchange bypassed supplied rows")
    let op := Operation.move ⟨entry.name, "values.mjs", [2], .exact []⟩
    let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
    let right ← transfer next
    let vs := OrderedMachine.active right
    unless vs.map (·.id) == swapped.map (·.id) do
      throw (IO.userError "expected a var/call exchange")
    deliveryAlias left us 42
    return
  if mode == "pair" then
    let [start, first, second, a, b] := us | throw (IO.userError "unexpected alias pair")
    let op := Operation.move ⟨entry.name, "values.mjs", [0, 1, 2, 3, 5], .exact [entry.name]⟩
    let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
    let right ← transfer next true
    let vs := OrderedMachine.active right
    unless vs.map (·.id) == [start, first, second, b, a].map (·.id) &&
        next.layout.strength == .allOutcomes do
      throw (IO.userError "missing exact linked alias swap")
    let some _ := MachineWritableSwap.schedule? original.ready us vs (some [3])
      | throw (IO.userError "earlier async startup hid two successful var initializers")
    -- Even before its initializer, the second var is hoisted and live.
    let some _ := MachineWritableSwap.check? original.ready [start, first] a b []
      | throw (IO.userError "lost the hoisted second binding across startup")
    let some _ := MachineExchange.checkSchedule? vs us 248 left.ready
      | throw (IO.userError "reverse alias pair refused")
    deliveryAlias left us 42
    deliveryAlias right vs 42

    -- Both sharing a live object and allocating a fresh peer are safe.
    -- Invoking the callback or reading the peer still needs rejection.
    let read (u : LinkedUnit) (name : Name) (e : Expr) : LinkedUnit :=
      (u.id, .decl .const name e, u.env)
    let x := read a "a" (.var "start")
    let y := read b "b" (.var "start")
    let some _ := MachineExchange.checkSchedule? [x, y] [y, x] 248 left.ready
      | throw (IO.userError "refused two copies of a hoisted function")
    let fresh := read b "b" (.obj [])
    let some _ := MachineExchange.checkSchedule? [x, fresh] [fresh, x] 248 left.ready
      | throw (IO.userError "refused allocation beside a hoisted function read")
    for rhs in [Expr.call (.var "start") [], .var "a"] do
      let unsafeRead := read b "b" rhs
      if (MachineExchange.checkSchedule? [x, unsafeRead] [unsafeRead, x] 248 left.ready).isSome then
        throw (IO.userError "accepted async dispatch or TDZ dependency")
    let .ok () initialized := Machine.runUnits 256 [x] left.ready
      | throw (IO.userError "could not initialize dependency control")
    let depends := read b "b" (.var "a")
    let overwrite := read b "a" (.var "start")
    for pair in [[a, depends], [depends, a], [a, overwrite]] do
      if (MachineExchange.checkSchedule? pair pair.reverse 248 initialized).isSome then
        throw (IO.userError "accepted an initialized read/write or write/write conflict")
    return
  if mode == "writer-append" || mode == "writer-conflict" then
    let [seed, call, append] := us | throw (IO.userError "unexpected writer/append schedule")
    let swapped := [seed, append, call]
    let expected := mode == "writer-append"
    for (xs, ys) in [(us, swapped), (swapped, us)] do
      unless (MachineExchange.checkSchedule? xs ys 248 left.ready).isSome == expected do
        throw (IO.userError "wrong writer/append binding dependency")
      if (MachineExchange.checkFootprintSchedule? [] xs ys 248 left.ready).isSome then
        throw (IO.userError "writer/append bypassed supplied rows")
    return
  if mode == "writer" || mode == "writer-read" then
    let [call, label] := us | throw (IO.userError "unexpected writer schedule")
    let expected := mode == "writer"
    for (xs, ys) in [(us, [label, call]), ([label, call], us)] do
      unless (MachineExchange.checkSchedule? xs ys 248 left.ready).isSome == expected do
        throw (IO.userError "confused a captured label with the parameter shadowing it")
      if (MachineExchange.checkSchedule? xs ys 0 left.ready).isSome then
        throw (IO.userError "ignored the call budget")
    if !expected then
      let .throw _ _ := Machine.runUnits 256 us left.ready
        | throw (IO.userError "expected a read before initialization")
    return
  if mode == "constant" then
    let [start, seed, spare, alias, marker, call] := us
      | throw (IO.userError "unexpected constant-call schedule")
    let op := Operation.move ⟨entry.name, "values.mjs", [0, 1, 2, 3, 5, 7], .exact []⟩
    let next ← IO.ofExcept ((graph.apply op []).mapError (·.reason))
    let right ← transfer next
    let vs := OrderedMachine.active right
    let moved := [start, seed, alias, call, spare, marker]
    unless vs.map (·.id) == moved.map (·.id) && next.layout.strength == .allOutcomes do
      throw (IO.userError "expected an exact mixed call and alias exchange")
    let some _ := MachineExchange.checkSchedule? us vs 248 left.ready
      | throw (IO.userError "missing mixed call exchange")
    let some _ := MachineExchange.checkSchedule? vs us 248 left.ready
      | throw (IO.userError "missing reverse mixed call exchange")
    deliveryAlias left us 42
    deliveryAlias right vs 42

    let some source := call.env.vars.lookup "make" | throw (IO.userError "missing callee")
    let some dest := call.env.vars.lookup "answer" | throw (IO.userError "missing result")
    let some other := call.env.vars.lookup "seed" | throw (IO.userError "missing decoy")
    let rebind := fun (u : LinkedUnit) (name : Name) (cell : Addr) =>
      show LinkedUnit from (u.id, u.stmt, { u.env with vars := (name, cell) :: u.env.vars.filter (·.1 != name) })
    for cell in [source, dest] do
      let conflict := rebind marker "marker" cell
      if (MachineExchange.checkSchedule? [call, conflict] [conflict, call] 248 left.ready).isSome then
        throw (IO.userError "accepted a literal overwriting the callee or result")
    let changed := rebind call "make" other
    if (MachineExchange.checkSchedule? us [start, seed, alias, changed, spare, marker] 248 left.ready).isSome then
      throw (IO.userError "accepted a changed call capture")
    let some unready := alias.env.vars.lookup "alias" | throw (IO.userError "missing alias")
    let some ⟨none, _⟩ := left.ready.cellAt unready | throw (IO.userError "expected alias in TDZ")
    let tdz := rebind call "make" unready
    if (MachineExchange.checkSchedule? [tdz, marker] [marker, tdz] 248 left.ready).isSome then
      throw (IO.userError "called an uninitialized binding")
    -- A callee that was a suitable function at link time need not still
    -- be one at the exchange site.
    let overwrite := rebind spare "spare" source
    if (MachineExchange.checkSchedule? [overwrite, call, marker] [overwrite, marker, call] 248 left.ready).isSome then
      throw (IO.userError "used the link-time closure after a prefix write")
    if (MachineExchange.checkSchedule? [call, marker] [marker, call] 7 left.ready).isSome then
      throw (IO.userError "insufficient call bound")
    return
  if mode == "mixed" then
    let [start, seed, spare, alias, extra] := us
      | throw (IO.userError "unexpected mixed alias schedule")
    let moved := [start, seed, extra, alias, spare]
    if (MachineExchange.checkStatic? us moved).isSome then
      throw (IO.userError "universal literal checker accepted a conditional alias")
    let some _ := MachineExchange.checkSchedule? us moved 248 left.ready
      | throw (IO.userError "compositional mixed exchange was unavailable")
    let some _ := MachineExchange.checkSchedule? moved us 248 left.ready
      | throw (IO.userError "compositional mixed exchange rejected the reverse script")
    deliveryAlias left us 34
    deliveryAlias left moved 34

    let (_, _, spareEnv) := spare
    let some decoy := spareEnv.vars.lookup "spare"
      | throw (IO.userError "mixed literal destination was missing")
    let wrongAlias : LinkedUnit := match alias with
      | (id, stmt, env) =>
        (id, stmt, {env with vars := env.vars.map fun (name, cell) =>
          (name, if name == "seed" then decoy else cell)})
    let wrongMoved := [start, seed, extra, wrongAlias, spare]
    if (MachineExchange.checkSchedule? us wrongMoved 248 left.ready).isSome then
      throw (IO.userError "mixed exchange accepted a changed alias capture")

    let dependencySource := [start, alias, seed, spare, extra]
    let dependencyTarget := [start, seed, alias, spare, extra]
    if (MachineExchange.checkSchedule? dependencySource dependencyTarget 248 left.ready).isSome then
      throw (IO.userError "mixed exchange crossed the alias source initializer")

    let throwingStart : LinkedUnit := match start with
      | (id, _, env) => (id, .throw (.num 1), env)
    let throwingSource := [throwingStart, seed, spare, alias, extra]
    let throwingTarget := [throwingStart, seed, extra, alias, spare]
    if (MachineExchange.checkSchedule? throwingSource throwingTarget 248 left.ready).isSome then
      throw (IO.userError "mixed exchange accepted a non-normal reached prefix")
    return
  if aliasCase then
    let [start, seed, spare, alias] := us | throw (IO.userError "unexpected alias schedule")
    let moved := [start, seed, alias, spare]
    let next ← IO.ofExcept ((graph.apply move []).mapError (·.reason))
    let right ← transfer next true
    let vs := OrderedMachine.active right
    unless vs.map (·.id) == moved.map (·.id) do
      throw (IO.userError "missing the requested alias exchange")
    if next.layout.strength != .allOutcomes then
      throw (IO.userError "missing the exact layout proof for the linked var source")
    for (xs, ys) in [(us, vs), (vs, us)] do
      let some _ := MachineWritableSwap.schedule? original.ready xs ys (some [2])
        | throw (IO.userError "failed to recover a live alias source after async startup")
    if (MachineExchange.checkStatic? us vs).isSome then
      throw (IO.userError "universal machine check accepted a conditional alias read")
    let some _ := MachineExchange.checkSchedule? us vs 248 left.ready
      | throw (IO.userError "reached-state alias proof was unavailable")
    let some _ := MachineExchange.checkSchedule? vs us 248 left.ready
      | throw (IO.userError "reached-state alias proof rejected the opposite pair order")
    deliveryAlias left us 34
    deliveryAlias right vs 34

    let (_, _, aliasEnv) := alias
    let (spareId, _, spareEnv) := spare
    let some source := aliasEnv.vars.lookup "seed"
      | throw (IO.userError "alias source capture was missing")
    let some decoy := spareEnv.vars.lookup "spare"
      | throw (IO.userError "spare cell was missing")
    if alias.stmt matches .decl .var .. then
      let .ok () reached := Machine.runUnits 256 [start, seed] left.ready
        | throw (IO.userError "alias prefix did not complete")
      let reader : LinkedUnit := (spareId, .decl .const "spare" (.var "alias"), spareEnv)
      if (MachineExchange.checkSchedule? [reader, alias] [alias, reader] 248 reached).isSome then
        throw (IO.userError "moved a var assignment ahead of its reader")
      -- Rebind only the destination. The same source remains live, but
      -- writing the spare const would throw both before and after its initialization.
      let wrongDest : LinkedUnit :=
        (alias.id, alias.stmt, {aliasEnv with vars := ("alias", decoy) :: aliasEnv.vars.filter (·.1 != "alias")})
      if (MachineWritableSwap.check? original.ready [start, seed] spare wrongDest []).isSome then
        throw (IO.userError "uniform exchange accepted a write to the peer destination")
      let .ok () initialized := Machine.runUnits 256 [spare] reached
        | throw (IO.userError "spare did not initialize")
      for state in [reached, initialized] do
        if (MachineExchange.effect? 248 state wrongDest).isSome then
          throw (IO.userError "accepted a var write to an uninitialized or immutable destination")
    let wrongAlias : LinkedUnit := match alias with
      | (id, stmt, env) =>
        (id, stmt, {env with vars := env.vars.map fun (name, cell) =>
          (name, if name == "seed" then decoy else cell)})
    let wrongMoved := [start, seed, wrongAlias, spare]
    if spare.stmt matches .decl _ _ (.regexp _) then
      if (MachineExchange.checkFootprintSchedule? [] us moved 248 left.ready).isSome then
        throw (IO.userError "alias/allocation exchange bypassed required footprints")
      if (MachineExchange.checkSchedule? [start, seed, spare, wrongAlias]
          [start, seed, wrongAlias, spare] 248 left.ready).isSome then
        throw (IO.userError "moved an alias before the allocation it reads")
      let shared : LinkedUnit := (alias.id, alias.stmt,
        {aliasEnv with vars := ("alias", decoy) :: aliasEnv.vars.filter (·.1 != "alias")})
      if (MachineExchange.checkSchedule? [start, seed, spare, shared]
          [start, seed, shared, spare] 248 left.ready).isSome then
        throw (IO.userError "accepted an alias writing the allocation's destination")
    if (MachineExchange.checkSchedule? us wrongMoved 248 left.ready).isSome then
      throw (IO.userError "reached-state proof accepted a changed source capture")

    let tdzSource := [start, alias, seed, spare]
    let tdzTarget := [start, seed, alias, spare]
    if (MachineWritableSwap.schedule? original.ready tdzSource tdzTarget).isSome then
      throw (IO.userError "uniform proof crossed the source initializer")
    if (MachineExchange.checkSchedule? tdzSource tdzTarget 248 left.ready).isSome then
      throw (IO.userError "reached-state proof crossed the source initializer")

    let uninitializedSource := [start, alias, spare, seed]
    let uninitializedTarget := [start, spare, alias, seed]
    if mode == "lexical" then
      let some ⟨none, _⟩ := left.ready.cellAt source
        | throw (IO.userError "expected a lexical binding in the temporal dead zone")
      if (MachineWritableSwap.check? original.ready [start] alias spare [seed]).isSome then
        throw (IO.userError "startup alone proved an uninitialized lexical source live")
      if (MachineExchange.checkSchedule? uninitializedSource uninitializedTarget 248 left.ready).isSome then
        throw (IO.userError "accepted an alias with a source in the temporal dead zone")

    let missingCells := left.ready.cells.modify source.region (fun row => row.extract 0 source.index)
    let missingSource := {left.ready with cells := missingCells}
    if (MachineExchange.checkSchedule? us moved 248 missingSource).isSome then
      throw (IO.userError "reached-state proof accepted a missing source cell")

    let interfering : LinkedUnit :=
      (spareId, .decl .const "spare" (.call (.var "mark") []), spareEnv)
    let interferingSource := [start, seed, alias, interfering]
    let interferingTarget := [start, seed, interfering, alias]
    if (MachineExchange.checkSchedule? interferingSource interferingTarget 248 left.ready).isSome then
      throw (IO.userError "reached-state proof crossed an effectful initializer")
    return
  let [start, a, b, c, last] := us | throw (IO.userError "unexpected active schedule")
  let moved := [start, c, a, b, last]
  if mode == "writes" then
    delivery left us 5 47
    delivery left moved 30 72
    if (MachineExchange.checkStatic? us moved).isSome then
      throw (IO.userError "exchanged conflicting writes")
    let .error refusal := graph.apply move [] | throw (IO.userError "accepted reordered calls")
    unless refusal.scheduleFailure.isSome do throw (IO.userError refusal.reason)
  else
    let next ← IO.ofExcept ((graph.apply move []).mapError (·.reason))
    let right ← transfer next
    let vs := OrderedMachine.active right
    unless vs.map (·.id) == moved.map (·.id) && next.layout.strength == .allOutcomes do
      throw (IO.userError "missing the two requested exchanges")
    let some _ := MachineExchange.checkStatic? us vs | throw (IO.userError "no direct machine proof")
    delivery left us 0 42
    delivery right vs 0 42

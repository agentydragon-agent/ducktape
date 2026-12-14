module

public import ClockBinding.Ordered

public section

namespace ClockBinding

open CoreJS CoreJS.HoistedFunctionLink

/-- A real final declaration reads the seed through its own (possibly
imported) name. No assumption about the outcome of this declaration. -/
theorem consume {p q : Program} {display : Display} {n : Nat}
    (links : OrderedLinks p q) (cfg : Startup.Config) (contract : HostPremises)
    (services : ECMAScriptStartup.Services Nat) (answer : Nat → Float)
    (indexed : ∀ i, services.clock i = some (answer i, i + 1))
    {s : State (contract.specialize (Startup.worldWith cfg services))}
    {env consumer : Env} {id useId : Nat} {x alias result : Name} {a b : Addr}
    (hit : Reached p display n [(id, .decl .const x now, env),
      (useId, .decl .const result (.var alias), consumer)] s)
    (target : env.vars.lookup x = some a) (fresh : s.cellAt a = some ⟨none, false⟩)
    (reads : Reads {s with region := id + 1})
    (declined : Startup.startFunction cfg message s.world.state.toWindow = none)
    (source : consumer.vars.lookup alias = some a) (dest : consumer.vars.lookup result = some b)
    (empty : s.cellAt b = some ⟨none, false⟩) (apart : b.region ≠ a.region) :
    ∃ final, runProgram (contract.specialize (Startup.worldWith cfg services)) display (n + 4) p = .ok () final ∧
      runProgram (contract.specialize (Startup.worldWith cfg services)) display (n + 4) q = .ok () final ∧
      readVar consumer result final = .ok (.num (answer s.world.state.input)) final := by
  let ms := answer s.world.state.input
  let next : Startup.RealmState Nat :=
    {s.world.state with input := s.world.state.input + 1, calls := s.world.state.calls.push "Date.now"}
  let middle := stored s a ms next
  let final := stored middle b ms next
  obtain ⟨_, _, reached, _, _, _⟩ := indexedClock links cfg contract services answer indexed hit target fresh reads declined
  have seedCell : middle.cellAt a = some ⟨some (.num ms), false⟩ :=
    setCell_self (s := {s with region := 0, world := {s.world with state := next}})
      (v := .num ms) fresh rfl
  have available : middle.cellAt b = some ⟨none, false⟩ := by
    simpa [middle, stored, State.cellAt, Array.getElem?_modify, apart, Ne.symm apart] using empty
  have copy : unitStep (n + 4) (useId, .decl .const result (.var alias), consumer) middle =
      .ok .normal final := by
    have cell : ({middle with region := useId + 1} : State _).cellAt a = some ⟨some (.num ms), false⟩ :=
      seedCell
    change ((readVar consumer alias >>= fun v => do
      initVar consumer result v
      pure Flow.normal) >>= fun flow => do
        modifyState fun t => {t with region := 0}
        pure flow) {middle with region := useId + 1} = _
    simp only [M.bind_apply, readVar, source, getState, cell, initVar, dest]
    rfl
  have done := reached.advance copy
  refine ⟨final, done.run, (done.transfer links).run, ?_⟩
  have cell : final.cellAt b = some ⟨some (.num ms), false⟩ :=
    setCell_self (v := .num ms) available rfl
  simp only [readVar, dest, M.bind_apply, getState, cell]
  rfl

open CoreJS.LinkedBehavior

/-- Conditional semantics of the checked pair. The contract supplies the
reads, not a deployment certificate. The two dispatch checks are independent
of the service: linking has not consumed any input. -/
theorem contracted {p q : Program} (links : OrderedLinks p q) (probe : CheckedLink p World.probe [])
    {env consumer : Env} {id useId : Nat} {x alias result : Name} {a b : Addr}
    (root : probe.ready.region = 0)
    (cut : executableUnits probe = [(id, .decl .const x now, env),
      (useId, .decl .const result (.var alias), consumer)])
    (target : env.vars.lookup x = some a) (fresh : probe.ready.cellAt a = some ⟨none, false⟩)
    (source : consumer.vars.lookup alias = some a) (dest : consumer.vars.lookup result = some b)
    (empty : probe.ready.cellAt b = some ⟨none, false⟩) (apart : b.region ≠ a.region)
    (route : hostAnswers probe.ready IntrinsicName.dateNow (.host "Date") [] = false)
    (declined : Startup.startFunction {} message {} = none)
    (services : ECMAScriptStartup.Services Nat) (answer : Nat → Float)
    (indexed : ∀ i, services.clock i = some (answer i, i + 1)) :
    let w := HostPremises.ecmascript.specialize (Startup.worldWith {} services)
    ∃ final, runProgram w [] 4 p = .ok () final ∧ runProgram w [] 4 q = .ok () final ∧
      readVar consumer result final = .ok (.num (answer services.initial)) final := by
  let w := HostPremises.ecmascript.specialize (Startup.worldWith {} services)
  let linked := probe.forWorld w []
  have hit : Reached p [] 0 [(id, .decl .const x now, env),
      (useId, .decl .const result (.var alias), consumer)] linked.ready :=
    ⟨linked, [], root, cut, rfl⟩
  have reads := contractReads (HostPremises.ecmascript.satisfied_specialize (Startup.worldWith {} services))
    {linked.ready with region := id + 1} route
  exact consume links {} HostPremises.ecmascript services answer indexed hit target fresh reads declined
    source dest empty apart

end ClockBinding

end

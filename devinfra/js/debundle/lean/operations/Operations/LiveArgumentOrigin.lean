module

public import Operations.SourceLinkOrigin

public section

namespace EsmSplit.Approaches.Operations.LiveArgumentOrigin

open CoreJS ModuleFiles SourceAllocation SourceLinkOrigin

variable {p : CallableReceiver.Plan} {tree : Readback} {c : SourceReplayWorld.Certified p tree}
    {program : Program}

/-- Evidence for a factory initializer in one of the two checked programs.
Replay the stock prefix before the selected declaration. Its identity,
rather than its position in the schedule, determines the allocation region. -/
structure Row (c : SourceReplayWorld.Certified p tree) (program : Program) where
  origin : Origin c
  hoist : Hoist origin program
  index : Nat
  id : Nat
  env : Env
  name : Name
  factory : Name
  value : Float
  unitAt : (unitsOf hoist.linked.linked)[index]? = some (id, .decl .const name (.call (.var factory) [.num value]), env)
  fuel : Nat
  prior : State World.probe
  reached : runUnits fuel ((unitsOf hoist.linked.linked).take index) hoist.linked.ready = .ok () prior
  resolved : Resolved hoist { prior with region := id + 1 } env factory
  allocation : Allocation origin { prior with region := id + 1 } hoist.fn (.num value)

def derive? (c : SourceReplayWorld.Certified p tree)
    (checked : program = p.initial.installed ∨ program = c.candidate)
    (fuel index : Nat) : Option (Row c program) := do
  (program.modules.flatMap (·.body)).findSome? fun unit => do
    let origin ← origin? c unit.1
    let hoist ← hoist? origin program checked
    let units := unitsOf hoist.linked.linked
    match hu : units[index]? with
    | some (id, .decl .const name (.call (.var factory) [.num value]), env) =>
      match hr : runUnits fuel (units.take index) hoist.linked.ready with
      | .ok () prior =>
        let start := {prior with region := id + 1}
        let ⟨resolved⟩ ← resolve? hoist start env factory
        let allocation ← allocate? origin start hoist.fn (.num value)
        return ⟨origin, hoist, index, id, env, name, factory, value, hu, fuel, prior, hr, resolved, allocation⟩
      | _ => none
    | _ => none

def Row.valid (r : Row c program) (s : State World.probe) (a : Addr) : Bool :=
  (r.allocation.check? s a 0).isSome && (r.allocation.observe? s a 0).isSome

/-- Supply a set of allocation witnesses, not a single expected address.
Only the live receiver selects the row. Dispatch still produces the text. -/
@[expose] def read (rows : List (Row c program)) (a : Addr) : M World.probe Val := fun s =>
  if rows.any (fun r => r.valid s a) then LiveClosureSource.read c.view a s
  else .unknown (.model "unverified live allocation") s

theorem exact_read {rows : List (Row c program)} {a s t v}
    (ok : read rows a s = .ok v t) :
    ∃ r ∈ rows, a = r.allocation.addr ∧
      r.allocation.closed = captured r.hoist.scope r.origin.d.factory ∧
      Live s a r.allocation.env r.origin.d.child ∧
      callFn 4 (.obj a) .undef [] s = .ok (.num r.value) s ∧
      v = .str r.origin.text ∧ t = s := by
  unfold read at ok
  split at ok
  · rename_i hit
    obtain ⟨r, mem, valid⟩ := List.any_eq_true.mp hit
    obtain ⟨x,y⟩ := Bool.and_eq_true_iff.mp valid
    obtain ⟨⟨addr, live, dispatch⟩, _⟩ := Option.isSome_iff_exists.mp x
    obtain ⟨⟨capture, _⟩, _⟩ := Option.isSome_iff_exists.mp y
    rw [RecursiveSource.intrinsic] at dispatch
    change LiveClosureSource.read c.view a s = _ at dispatch
    rw [dispatch] at ok
    cases ok
    exact ⟨r, mem, addr, r.resolved.scope r.allocation, live, capture, rfl, rfl⟩
  · contradiction

end EsmSplit.Approaches.Operations.LiveArgumentOrigin

end

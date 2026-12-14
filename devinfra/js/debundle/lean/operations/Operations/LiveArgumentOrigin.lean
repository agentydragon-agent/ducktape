module

public import Operations.SourceAllocation

public section

namespace EsmSplit.Approaches.Operations.LiveArgumentOrigin

open CoreJS ModuleFiles SourceAllocation

variable {p : CallableReceiver.Plan} {tree : Readback} {c : SourceReplayWorld.Certified p tree}
    {program : Program}

/-- Evidence for a factory initializer in one of the two checked programs.
Replay the stock prefix before the selected declaration. Its identity,
rather than its position in the schedule, determines the allocation region. -/
structure Row (c : SourceReplayWorld.Certified p tree) (program : Program) where
  checked : program = p.initial.installed ∨ program = c.candidate
  linked : List (CoreJS.Module × Env)
  ready : State World.probe
  linkedAt : link program (initialState World.probe program.regions p.final.startupDisplay) = .ok linked ready
  index : Nat
  id : Nat
  env : Env
  name : Name
  factory : Name
  value : Float
  unitAt : (unitsOf linked)[index]? = some (id, .decl .const name (.call (.var factory) [.num value]), env)
  fuel : Nat
  prior : State World.probe
  reached : runUnits fuel ((unitsOf linked).take index) ready = .ok () prior
  fn : Addr
  resolved : readVar env factory { prior with region := id + 1 } =
    .ok (.obj fn) { prior with region := id + 1 }
  origin : Origin c
  allocation : Allocation origin { prior with region := id + 1 } fn (.num value)

def derive? (c : SourceReplayWorld.Certified p tree)
    (checked : program = p.initial.installed ∨ program = c.candidate)
    (fuel index : Nat) : Option (Row c program) := do
  match hl : link program (initialState World.probe program.regions p.final.startupDisplay) with
  | .ok linked ready =>
    match hu : (unitsOf linked)[index]? with
    | some (id, .decl .const name (.call (.var factory) [.num value]), env) =>
      match hr : runUnits fuel ((unitsOf linked).take index) ready with
      | .ok () prior =>
        let start := {prior with region := id + 1}
        match hf : readVar env factory start with
        | .ok (.obj fn) after =>
          let ⟨same⟩ ← StateMatch.probe after start
          (unitsOf linked).findSome? fun u => do
            let origin ← origin? c u.id
            let allocation ← allocate? origin start fn (.num value)
            return ⟨checked, linked, ready, hl, index, id, env, name, factory, value,
              hu, fuel, prior, hr, fn, hf.trans (congrArg (Res.ok (Val.obj fn)) same), origin, allocation⟩
        | _ => none
      | _ => none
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
    ∃ r ∈ rows, a = r.allocation.addr ∧ Live s a r.allocation.env r.origin.d.child ∧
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
    exact ⟨r, mem, addr, live, capture, rfl, rfl⟩
  · contradiction

end EsmSplit.Approaches.Operations.LiveArgumentOrigin

end

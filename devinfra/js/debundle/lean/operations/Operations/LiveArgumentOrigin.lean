module

public import Operations.SourceLinkOrigin
import EsmSplit.CoreJS.Fuel
import EsmSplit.CoreJS.Schedule

public section

namespace EsmSplit.Approaches.Operations.LiveArgumentOrigin

open CoreJS ModuleFiles SourceAllocation SourceLinkOrigin

variable {p : CallableReceiver.Plan} {tree : Readback} {c : SourceReplayWorld.Certified p tree}
    {program : Program}

/-- Evidence for a factory initializer in one of the two checked programs.
The prefix must complete in the stock interpreter: an earlier conversion
requiring guarded source dispatch is outside this rule. The unit identity,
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
  enough : 6 ≤ fuel
  saved : State World.probe
  wrote : initVar env name (.obj allocation.addr) allocation.state = .ok () saved
  stored : readVar env name { saved with region := 0 } =
    .ok (.obj allocation.addr) { saved with region := 0 }

/-- Six levels pay for the declaration, direct call expression and four-level
factory call. A longer stock run executes the very same allocation. -/
theorem Row.initialized (r : Row c program) :
    runUnits r.fuel ((unitsOf r.hoist.linked.linked).take (r.index + 1)) r.hoist.linked.ready =
      .ok () { r.saved with region := 0 } := by
  have takeNext {α : Type} (xs : List α) (i : Nat) (x : α) (h : xs[i]? = some x) :
      xs.take (i + 1) = xs.take i ++ [x] := by
    induction i generalizing xs with
    | zero => cases xs <;> simp_all
    | succ i ih =>
      cases xs with
      | nil => contradiction
      | cons y ys => exact congrArg (List.cons y) (ih ys h)
  have step : runUnit r.fuel r.env r.id (.decl .const r.name (.call (.var r.factory) [.num r.value]))
      r.prior = .ok .normal { r.saved with region := 0 } := by
    obtain ⟨n, fuel⟩ : ∃ n, r.fuel = n + 6 := ⟨r.fuel - 6, by have := r.enough; omega⟩
    have call := (mono (W := World.probe) 4 (n + 4) (by omega)).call
      (.obj r.hoist.fn) .undef [.num r.value] { r.prior with region := r.id + 1 }
    unfold Res.le at call
    rw [r.allocation.call] at call
    rcases call with fail | call
    · contradiction
    rw [fuel]
    have args : evalArgs (n + 4) r.env [.num r.value] (W := World.probe) = pure [.num r.value] := rfl
    simp only [runUnit, inRegion, execStmt, evalExpr, directExprCall, M.bind_apply, modifyState,
      r.resolved.callee, args, pure_bind, ← call, r.wrote]
    rfl
  rw [takeNext _ _ _ r.unitAt, runUnits_append]
  simp only [M.bind_apply, r.reached, runUnits, step]
  rfl

def derive? (c : SourceReplayWorld.Certified p tree)
    (checked : program = p.initial.installed ∨ program = c.candidate)
    (fuel index : Nat) : Option (Row c program) := do
  if enough : 6 ≤ fuel then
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
          match hw : initVar env name (.obj allocation.addr) allocation.state with
          | .ok () saved =>
            let done := { saved with region := 0 }
            match hs : readVar env name done with
            | .ok v after =>
              let ⟨addr⟩ ← SyntaxMatch.scalarEq v (.obj allocation.addr)
              let ⟨same⟩ ← StateMatch.probe after done
              return ⟨origin, hoist, index, id, env, name, factory, value, hu, fuel, prior, hr,
                resolved, allocation, enough, saved, hw, by rw [addr, same] at hs; exact hs⟩
            | _ => none
          | _ => none
        | _ => none
      | _ => none
  else none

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
      (∃ done, runUnits r.fuel ((unitsOf r.hoist.linked.linked).take (r.index + 1))
        r.hoist.linked.ready = .ok () done ∧ readVar r.env r.name done = .ok (.obj a) done) ∧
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
    exact ⟨r, mem, addr, r.resolved.scope r.allocation,
      ⟨_, r.initialized, by rw [addr]; exact r.stored⟩, live, capture, rfl, rfl⟩
  · contradiction

end EsmSplit.Approaches.Operations.LiveArgumentOrigin

end

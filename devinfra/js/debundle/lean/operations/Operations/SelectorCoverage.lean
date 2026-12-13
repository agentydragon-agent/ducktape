module

public import Operations.SelectorResolution

public section

namespace EsmSplit.Approaches.Operations.SelectorCoverage

open SelectorReadback Resolved

variable {initial : GraphState} {existing : List String} {mode : Bool} {input : GraphInput}

/-- Only a singleton refusal on a prefix of this execution discharges an
owner. Failed whole batches and cycle steps are provisional. -/
def Failed (run : Selection initial existing mode) (move : Move) : Prop :=
  ∃ prior : Selection initial existing true, prior.steps.toList <+: run.steps.toList ∧
    ∃ step why, step.moves = [move] ∧ prior.push step = .error why

structure Refusals (run : Selection initial existing mode) where
  moves : List Move
  failed : ∀ m ∈ moves, Failed run m

def noneRefused (run : Selection initial existing mode) : Refusals run :=
  ⟨[], by simp⟩

variable {run next : Selection initial existing true} {step : Step}

def Refusals.advance (old : Refusals run) (ok : run.push step = .ok next) : Refusals next :=
  ⟨old.moves, by
    have steps := Selection.push_steps ok
    intro m mem
    obtain ⟨prior, pre, refused⟩ := old.failed m mem
    exact ⟨prior, pre.trans ⟨[step], steps.symm⟩, refused⟩⟩

def Refusals.record (old : Refusals run) {why} (bad : run.push step = .error why) :
    Refusals run :=
  match single : step.moves with
  | [m] => ⟨m :: old.moves, by
      intro move mem
      rcases List.mem_cons.mp mem with rfl | prior
      · exact ⟨run, List.prefix_refl _, step, why, single, bad⟩
      · exact old.failed move prior⟩
  | _ => old

abbrev Owner := String × String

def key (move : Move) : Owner := (move.chunk, move.owner)

/-- Import priority alone is not a request. Start with all authored
selectors, including anonymous structural claims, before exclusions. -/
def requestedOwners (sources : List (SelectorResolution.Checked input)) : List Owner :=
  sources.flatMap fun source =>
    let direct := (SelectorResolution.pins source.modules).map (·.owner)
    let structural := (SelectorResolution.targets source.modules).map (·.owner)
    (direct ++ structural).map (source.chunk.chunk, ·)

def excludedKeys (excluded : List ChunkOwner) : List Owner :=
  excluded.map fun e => (e.chunk, e.owner)

/-- Every intended key is either explicitly skipped or attempted once.
Every attempt has exactly one terminal disposition. -/
structure Partition (wanted excluded attempted refused published : List Owner) : Prop where
  skips : ∀ k ∈ excluded, k ∈ wanted
  needed : ∀ k ∈ wanted, k ∈ excluded ∨ k ∈ attempted
  attempts : ∀ k ∈ attempted, k ∈ wanted ∧ k ∉ excluded
  once : attempted.Nodup
  decided : ∀ k ∈ attempted, k ∈ refused ++ published
  only : ∀ k ∈ refused ++ published, k ∈ attempted
  unique : (refused ++ published).Nodup

def partition (wanted excluded attempted refused published : List Owner) :
    Except String (PLift (Partition wanted excluded attempted refused published)) := do
  let outcomes := refused ++ published
  if skips : ∀ k ∈ excluded, k ∈ wanted then
    if needed : ∀ k ∈ wanted, k ∈ excluded ∨ k ∈ attempted then
      if attempts : ∀ k ∈ attempted, k ∈ wanted ∧ k ∉ excluded then
        if once : attempted.Nodup then
          if decided : ∀ k ∈ attempted, k ∈ outcomes then
            if only : ∀ k ∈ outcomes, k ∈ attempted then
              if unique : outcomes.Nodup then
                return ⟨⟨skips, needed, attempts, once, decided, only, unique⟩⟩
              throw "duplicate selector owner outcome"
            throw "unexpected selector owner outcome"
          throw "missing selector owner outcome"
        throw "duplicate selector owner attempt"
      throw "unexpected or excluded selector owner attempted"
    throw "required selector owner not attempted"
  throw "unknown selector owner exclusion"

variable {sources : List (SelectorResolution.Checked input)} {excluded : List ChunkOwner}
  {attempts : List Move} {selection : Selection initial existing mode}
  {failed : Refusals selection}

def Covers (sources : List (SelectorResolution.Checked input)) (excluded : List ChunkOwner)
    (attempts : List Move) (selection : Selection initial existing mode) (failed : Refusals selection) : Prop :=
  Partition (requestedOwners sources) (excludedKeys excluded) (attempts.map key)
    (failed.moves.map key) (selection.moves.map key)

def check (sources : List (SelectorResolution.Checked input)) (excluded : List ChunkOwner)
    (attempts : List Move) (selection : Selection initial existing mode) (failed : Refusals selection) :
    Except String (PLift (Covers sources excluded attempts selection failed)) :=
  partition (requestedOwners sources) (excludedKeys excluded) (attempts.map key)
    (failed.moves.map key) (selection.moves.map key)

theorem Covers.required (proof : Covers sources excluded attempts selection failed)
    {k : Owner} (wanted : k ∈ requestedOwners sources) (required : k ∉ excludedKeys excluded) :
    k ∈ attempts.map key ∧
    ((∃ m, key m = k ∧ Failed selection m) ∨ ∃ m ∈ selection.moves, key m = k) := by
  have tried := (Partition.needed proof k wanted).resolve_left required
  refine ⟨tried, ?_⟩
  rcases List.mem_append.mp (Partition.decided proof k tried) with rejected | accepted
  · obtain ⟨m, mem, eq⟩ := List.mem_map.mp rejected
    exact .inl ⟨m, eq, failed.failed m mem⟩
  · exact .inr (List.mem_map.mp accepted)

end EsmSplit.Approaches.Operations.SelectorCoverage

end

module

public import Operations.GraphRealization
public import Operations.Resolved

public section

namespace EsmSplit.Approaches.Operations.SelectorReadback

open Resolved GraphRealization

/-- Keep resolved owner and member IDs, including the actual import lists
chosen by conversion after earlier refusals. -/
def checks (sequential : Bool) (steps : List Step) : List (List Nat × Step) :=
  if sequential then steps.map fun step => (step.ids, step)
  else if steps.isEmpty then [] else [(steps.flatMap Step.ids, Step.batch steps)]

def operations (sequential : Bool) (steps : List Step) : List Operation :=
  (checks sequential steps).map (·.2.operation)

structure Selection (initial : GraphState) (existing : List String) (sequential : Bool) where
  steps : Array Step
  state : GraphState
  ran : applyAll (·.apply · existing) initial (operations sequential steps.toList) = .ok state

variable {initial : GraphState} {existing : List String} {sequential : Bool}

def Selection.moves (run : Selection initial existing sequential) : List Move :=
  run.steps.toList.flatMap (·.moves)

def execute (initial : GraphState) (existing : List String) (sequential : Bool) (steps : List Step) :
    Except LogRefusal (Selection initial existing sequential × Array (Option Level)) :=
  match ran : applyAll (leveled (·.layout.strength) (·.apply · existing))
      (initial, #[]) (operations sequential steps) with
  | .error why => .error why
  | .ok (state, levels) =>
    .ok (⟨steps.toArray, state, by
      rw [List.toList_toArray]
      exact GraphState.applyAll_accepted ran⟩, levels)

def empty (initial : GraphState) (existing : List String) : Selection initial existing true :=
  ⟨#[], initial, applyAll_nil _ _⟩

/-- Only successful requests extend this prefix. A refused cycle that
conversion subsequently splits never appears as an accepted batch. -/
def Selection.push (run : Selection initial existing true) (step : Step) :
    Except Refusal (Selection initial existing true) :=
  match accepted : run.state.apply step.operation existing with
  | .error why => .error why
  | .ok state =>
    .ok ⟨run.steps.push step, state, by
      have prior := run.ran
      simp only [operations, checks, Array.toList_push, List.map_append, List.map_cons, List.map_nil, ite_true]
        at prior ⊢
      exact applyAll_snoc prior accepted⟩

abbrev Facts := GraphModule → RenameFacts

structure NameRequest where
  request : Rename
  previewNames : Bool

def rename (facts : Facts) (claims : RenameClaims) (state : GraphState) (edit : NameRequest) :
    Except RenameRefusal GraphState := do
  distinct claims edit.request
  state.rename facts edit.request.operation edit.previewNames

/-- The retained rename log uses the same per-chunk cache and collision
claims as the attempt, even when one of the other claimants was refused. -/
structure Names (start : GraphState) (facts : Facts) (claims : RenameClaims) where
  kept : Array NameRequest
  state : GraphState
  ran : kept.toList.foldlM (rename facts claims) start = .ok state
  unchanged : state.checked.program = start.checked.program

def unchanged (start : GraphState) (facts : Facts) (claims : RenameClaims) : Names start facts claims :=
  ⟨#[], start, rfl, rfl⟩

variable {start : GraphState} {facts : Facts} {claims : RenameClaims}

def Names.push (names : Names start facts claims) (request : Rename) (previewNames := false) :
    Except RenameRefusal (Names start facts claims) :=
  match accepted : rename facts claims names.state ⟨request, previewNames⟩ with
  | .error why => .error why
  | .ok state =>
    .ok ⟨names.kept.push ⟨request, previewNames⟩, state, by
      rw [Array.toList_push, List.foldlM_append, names.ran]
      simp [accepted, bind, Except.bind, pure, Except.pure], by
      simp only [rename, bind, Except.bind] at accepted
      split at accepted
      · contradiction
      · exact (GraphState.rename_checked accepted).trans names.unchanged⟩

/-- Batch assembly can update a declared import order. It must not
redirect a single source, target or ordinal, even between equal-size owners. -/
structure Agrees (moves : List Move) (ops : List Operation) (final : GraphState) : Prop where
  selections : (moves.map (·.operation)).map PlacementIntent.selection =
    (ops.flatMap Operation.moveOps).map PlacementIntent.selection
  layout : final.layout.moves = ops.flatMap Operation.moveOps

def check (moves : List Move) (ops : List Operation) (final : GraphState) :
    Except String (PLift (Agrees moves ops final)) :=
  if h : (moves.map (·.operation)).map PlacementIntent.selection =
      (ops.flatMap Operation.moveOps).map PlacementIntent.selection then
    if layout : final.layout.moves = ops.flatMap Operation.moveOps then
      .ok ⟨⟨h, layout⟩⟩
    else .error "accepted selector operations differ from the final graph"
  else .error "accepted selector moves differ from the executed owner selections"

/-- The physical witness refers to the original selections, the exact
accepted graph operations and the final state of the retained rename log. -/
structure Published {input : GraphInput} (run : Selection initial existing sequential)
    (names : Names run.state facts claims) (tree : ModuleFiles.Readback) : Prop where
  exactSelections : Agrees run.moves (operations sequential run.steps.toList) names.state
  realized : Realized input initial names.state (operations sequential run.steps.toList) tree
  selected : PlacementIntent.Realizes initial.before input.widths
    (run.moves.map (·.operation)) names.state.checked.program

theorem published {ps entry input tree} (initialized : GraphState.init ps entry input = .ok initial)
    (run : Selection initial existing sequential) (names : Names run.state facts claims)
    (agree : Agrees run.moves (operations sequential run.steps.toList) names.state)
    (physical : GraphRealization.Checked input initial names.state tree) :
    Published (input := input) run names tree := by
  have placed := GraphState.applyAll_placement initialized run.ran
  rw [← names.unchanged] at placed
  exact ⟨agree, ⟨physical, placed⟩, placed.of_selections agree.selections⟩

end EsmSplit.Approaches.Operations.SelectorReadback

end

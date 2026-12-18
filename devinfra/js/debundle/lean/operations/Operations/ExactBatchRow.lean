module

public import Operations.GraphRealization
public import Operations.Resolved

@[expose] public section
namespace EsmSplit.Approaches.Operations.ExactBatchRow

open Resolved

/-- Distinct module requests in first-occurrence order. Multiple imported names
from one provider are one ESM request. A missing module is not an empty row. -/
def requests (p : CoreJS.Program) (file : String) : Option (List String) :=
  (p.modules.find? (·.name == file)).map fun m => (m.imports.map (·.source)).eraseDups

/-- For an existing, non-target module, compare the selected operation's last
step row (the lookup characterized by batchRequests) with the accepted layout.
The application witness excludes an inferred replacement or an unrelated run. -/
structure Placed (current : GraphState) (existing : List String) (steps : List Step)
    (final : GraphState) (file : String) (order : List String) : Prop where
  applied : current.apply (Step.batch steps) existing = .ok final
  nonTarget : file ∉ (steps.flatMap (·.moves)).map (·.operation.target)
  last : (steps.flatMap (·.imports)).reverse.lookup file = some order
  placed : requests final.checked.program file = some order

def check {current existing steps final} (applied : current.apply (Step.batch steps) existing = .ok final)
    (file : String) : Except String (Σ order, PLift (Placed current existing steps final file order)) := do
  if target : file ∈ (steps.flatMap (·.moves)).map (·.operation.target) then throw "expected a non-target"
  else
    match last : (steps.flatMap (·.imports)).reverse.lookup file with
    | none => throw "no declared row"
    | some order =>
      if placed : requests final.checked.program file = some order then
        return ⟨order, ⟨⟨applied, target, last, placed⟩⟩⟩
      else throw "effective request order differs from the layout"

theorem Placed.readback {current existing steps final file order input initial tree}
    (row : Placed current existing steps final file order)
    (physical : GraphRealization.Checked input initial final tree) :
    (GraphRealization.decode input final tree).map (requests · file) = .ok (some order) := by
  rw [physical.decoded]
  exact congrArg Except.ok row.placed

end EsmSplit.Approaches.Operations.ExactBatchRow
end

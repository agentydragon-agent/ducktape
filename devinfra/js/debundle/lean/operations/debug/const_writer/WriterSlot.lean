module

public import Operations.GraphRealization

public section

namespace EsmSplit.Approaches.Operations.ConstWriter

open CoreJS ModuleFiles GraphRealization

/-- For every accepted routed writer, the complete nonempty parser report selects
one owner/name. The *physical* decoder found exactly one direct write in that
owner's sole body row, and this very module is covered by the physical slot scan.
A parser report on its own cannot supply either the ordinal or the number of writes. -/
theorem checkedWriterScan {input initial final tree} {req : LiteralWriterRoute.Request}
    (checked : GraphRealization.Checked input initial final tree) (selected : literalSplit? final.parts = some req) :
    physical input final tree = .ok final.checked.program ∧
    tree.writtenImports.toList.filter (fun row => !row.2.isEmpty) =
      [(req.owner, [req.localWriter.source.x])] ∧
    ∃ m label value span, final.checked.program.find req.owner = some m ∧
      m.body = [(req.localWriter.source.writerId, .funDecl (.mk label .normal false []
        [.expr (.assign (.frozen req.localWriter.source.x) (.num value))] span))] ∧
      Scanned initial final tree m := by
  have evidence := checked.writes
  rw [selected] at evidence
  cases evidence with
  | routed same _ write =>
    obtain ⟨m, label, value, span, found, body⟩ := write.body
    exact ⟨same, write.reports, m, label, value, span, found, body,
      checked.sites m (List.mem_of_find?_eq_some found)⟩

end EsmSplit.Approaches.Operations.ConstWriter

end

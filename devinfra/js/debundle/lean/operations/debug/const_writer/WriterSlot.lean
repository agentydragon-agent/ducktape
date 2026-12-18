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

/-- Inspect the concrete slot through the public API: Scanned's definition is
opaque to importers. Demand the same single slot both before and after restoring
names, then use locate on the requested ordinal. -/
def checkWriterSlot {input initial final tree} {req : LiteralWriterRoute.Request}
    (checked : GraphRealization.Checked input initial final tree) (selected : literalSplit? final.parts = some req) :
    Except String (PLift (physical input final tree = .ok final.checked.program ∧
      tree.writtenImports.toList.filter (fun row => !row.2.isEmpty) =
        [(req.owner, [req.localWriter.source.x])] ∧
      ∃ raw shown restored site,
        tree.files.get? req.owner = some raw ∧ ESTreeUnits.nodes raw = .ok shown ∧
        ESTreeUnits.nodes (restore final req.owner raw) = .ok restored ∧
        LinkedInput.executableSlots shown = LinkedInput.executableSlots restored ∧
        (LinkedInput.executableSlots shown).size = 1 ∧
        Located initial final req.owner shown restored (LinkedInput.executableSlots shown)
          req.localWriter.source.writerId 0 site)) := do
  let facts := checkedWriterScan checked selected
  match file : tree.files.get? req.owner with
  | none => throw "missing writer"
  | some raw =>
    match read : ESTreeUnits.nodes raw, logical : ESTreeUnits.nodes (restore final req.owner raw) with
    | .error why, _ | _, .error why => throw why
    | .ok shown, .ok restored =>
      if count : (LinkedInput.executableSlots shown).size = 1 then
        if same : LinkedInput.executableSlots shown = LinkedInput.executableSlots restored then
          let ⟨site, located⟩ ← locate initial final req.owner shown restored (LinkedInput.executableSlots shown)
            req.localWriter.source.writerId 0
          return ⟨facts.1, facts.2.1, raw, shown, restored, site, file, read, logical, same, count, located⟩
      throw "writer requires exactly one physical slot preserved by restoration"

end EsmSplit.Approaches.Operations.ConstWriter

end

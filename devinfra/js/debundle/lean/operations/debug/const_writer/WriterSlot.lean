module

public import Operations.GraphRealization

public section

namespace EsmSplit.Approaches.Operations.ConstWriter

open CoreJS ModuleFiles GraphRealization

/-- The parser reports names, not counts of assignment expressions. For this route
the independently decoded writer body fixes both the expression and its ordinal.
Scanning that same file locates the ordinal at its only executable slot. -/
theorem checkedWriterSlot {input initial final tree} {req : LiteralWriterRoute.Request}
    (checked : GraphRealization.Checked input initial final tree) (selected : literalSplit? final.parts = some req) :
    physical input final tree = .ok final.checked.program ∧
    tree.writtenImports.toList.filter (fun row => !row.2.isEmpty) =
      [(req.owner, [req.localWriter.source.x])] ∧
    ∃ raw shown restored site,
      tree.files.get? req.owner = some raw ∧
      ESTreeUnits.nodes raw = .ok shown ∧
      ESTreeUnits.nodes (restore final req.owner raw) = .ok restored ∧
      LinkedInput.executableSlots shown = LinkedInput.executableSlots restored ∧
      (LinkedInput.executableSlots shown).size = 1 ∧
      Located initial final req.owner shown restored (LinkedInput.executableSlots shown)
        req.localWriter.source.writerId 0 site := by
  have evidence := checked.writes
  rw [selected] at evidence
  cases evidence with
  | routed same _ write =>
    obtain ⟨m, label, value, span, found, body⟩ := write.body
    change final.checked.program.modules.find? (·.name == req.owner) = some m at found
    have name : m.name = req.owner := by simpa using List.find?_some found
    obtain ⟨raw, shown, restored, file, read, logical, slots, count, sites⟩ :=
      checked.sites m (List.mem_of_find?_eq_some found)
    rw [body] at sites count
    obtain ⟨site, located⟩ := sites
      ((req.localWriter.source.writerId, .funDecl (.mk label .normal false []
        [.expr (.assign (.frozen req.localWriter.source.x) (.num value))] span)), 0) (by simp)
    exact ⟨same, write.reports, raw, shown, restored, site, name ▸ file, read, name ▸ logical,
      slots, count, name ▸ located⟩

end EsmSplit.Approaches.Operations.ConstWriter

end
